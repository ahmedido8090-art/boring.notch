//
//  NotchBannerCenter.swift
//  boringNotch
//
//  The one place that decides what drops out of the notch. Every banner
//  (a system notification, a device connecting…) is submitted here and the
//  center alone owns what is on screen, what waits, and for how long, so the
//  rest of the notch (visualizer, lyrics) asks one question — "is a banner
//  showing?" — instead of knowing about each source.
//
//  Rules:
//  • One banner at a time. A banner never interrupts one of equal or higher
//    priority; it waits its turn (FIFO inside a priority, higher first).
//  • A strictly higher priority interrupts. Informational banners that are
//    pre-empted are dropped (stale by the time they'd return); ones marked
//    `requeueIfPreempted` (messages) go back to the front of the queue.
//  • Same id = update in place (a device's battery arriving, a re-delivered
//    notification), never a second banner.
//  • Backlog shortens the on-screen time so a burst clears quickly, but a
//    banner is always readable for `minimumVisible` first.
//  • Hovering holds the countdown; leaving resumes it.
//  • After a banner leaves, the next one waits for the retract animation.
//

import AppKit
import Combine
import Defaults
import Foundation

struct DeviceBanner: Equatable {
    enum Event: Equatable { case connected, disconnected, lowBattery, charged }

    struct Battery: Equatable {
        var left: Int?
        var right: Int?
        var caseLevel: Int?
        var main: Int?

        var isEmpty: Bool { left == nil && right == nil && caseLevel == nil && main == nil }
    }

    /// The readings as the battery tracker wants them.
    var levels: [String: Int] {
        var result: [String: Int] = [:]
        for (key, value) in [("left", battery.left), ("right", battery.right), ("case", battery.caseLevel), ("main", battery.main)] {
            if let value { result[key] = value }
        }
        return result
    }

    let event: Event
    let name: String
    /// SF Symbol for the device.
    let symbol: String
    /// Where the sound went (disconnects only).
    let fallbackOutput: String?
    var battery: Battery
    /// For low-battery banners: a guess from the drain rate.
    var minutesLeft: Int?
    /// For charge-complete banners: which parts reached 100%.
    var chargedParts: [String] = []
}

/// A banner that is not a system notification or a device: the track-change
/// toast and the daily task prompts.
struct CustomBanner: Equatable {
    enum Kind: Equatable {
        case track
        case tasksPlan
        case tasksReview
        case tasksDone
        case wellbeing
        case message
    }

    let kind: Kind
    let title: String
    let subtitle: String?
    /// SF Symbol used when there is no artwork.
    let symbol: String
    var artwork: NSImage?
    /// Accent colour of the glow ring (track toast uses the album colour).
    var accent: NSColor?

    static func == (lhs: CustomBanner, rhs: CustomBanner) -> Bool {
        lhs.kind == rhs.kind && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle
            && lhs.symbol == rhs.symbol && lhs.artwork === rhs.artwork && lhs.accent == rhs.accent
    }
}

struct NotchBanner: Identifiable, Equatable {
    enum Content: Equatable {
        case notification(SystemNotification)
        case device(DeviceBanner)
        case custom(CustomBanner)
    }

    enum Priority: Int, Comparable {
        /// Pure information that is stale quickly (a device went away).
        case low = 0
        /// Messages and device arrivals.
        case normal = 1
        case high = 2

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: String
    var content: Content
    let priority: Priority
    /// nil = the user's notification display duration.
    let duration: TimeInterval?
    /// Text replaced by a placeholder until hover.
    var hidden = false
    /// No sound or haptic when it lands.
    var silent = false
    let requeueIfPreempted: Bool
    let submittedAt = Date()

    var notification: SystemNotification? {
        if case .notification(let n) = content { return n }
        return nil
    }

    var isDevice: Bool {
        if case .device = content { return true }
        return false
    }

    var custom: CustomBanner? {
        if case .custom(let c) = content { return c }
        return nil
    }

    /// Everything but a system notification has no other presentation, so it
    /// drops whatever the notification style is.
    var alwaysDrops: Bool { notification == nil }
}

@MainActor
final class NotchBannerCenter: ObservableObject {
    static let shared = NotchBannerCenter()

    @Published private(set) var active: NotchBanner?
    @Published private(set) var queue: [NotchBanner] = []

    private let queueLimit = 5
    private let minimumVisible: TimeInterval = 1.5
    private let backlogVisible: TimeInterval = 3.0
    /// The drop's retract animation (0.85s, scaled by the speed setting) plus
    /// a beat, so the next banner never lands on one still folding away.
    private var retractGap: TimeInterval {
        0.95 / max(Defaults[.notificationAnimationSpeed], 0.25)
    }
    private let staleAfter: TimeInterval = 90

    private var shownAt = Date()
    private var isHeld = false
    private var dismissTask: Task<Void, Never>?
    private var promoteTask: Task<Void, Never>?
    private var holdWatchdog: Task<Void, Never>?
    private var gapUntil = Date.distantPast

    private init() {}

    // MARK: Submitting

    func submit(_ banner: NotchBanner) {
        // Update in place.
        if let current = active, current.id == banner.id {
            var updated = banner
            updated.hidden = current.hidden || banner.hidden
            active = updated
            if !isHeld { scheduleDismiss(after: remainingTime(for: updated, restart: true)) }
            return
        }
        if let index = queue.firstIndex(where: { $0.id == banner.id }) {
            queue[index] = banner
            return
        }

        guard let current = active else {
            if Date() < gapUntil {
                enqueue(banner)
                ensurePromotion()
            } else {
                show(banner)
            }
            return
        }

        if banner.priority > current.priority {
            if current.requeueIfPreempted { queue.insert(current, at: 0) }
            show(banner)
            return
        }

        enqueue(banner)
        // Backlog: don't keep the screen occupied longer than needed.
        if !isHeld { scheduleDismiss(after: remainingTime(for: current, restart: false)) }
    }

    func contains(id: String) -> Bool {
        active?.id == id || queue.contains { $0.id == id }
    }

    // MARK: Dismissing

    func dismiss(id: String) {
        if active?.id == id {
            dismissActive()
        } else {
            queue.removeAll { $0.id == id }
        }
    }

    func dismissActive() {
        guard active != nil else { return }
        dismissTask?.cancel()
        dismissTask = nil
        // The pointer that was holding it is no longer over anything.
        isHeld = false
        holdWatchdog?.cancel()
        holdWatchdog = nil
        active = nil
        gapUntil = Date().addingTimeInterval(retractGap)
        if !queue.isEmpty { ensurePromotion() }
    }

    /// Opening the notch gives informational banners nowhere to live.
    func dismissInformational() {
        queue.removeAll { $0.isDevice || $0.custom != nil }
        if active?.isDevice == true || active?.custom != nil { dismissActive() }
    }

    func clearNotifications() {
        queue.removeAll { $0.notification != nil }
        if active?.notification != nil { dismissActive() }
    }

    // MARK: Hover

    func hold() {
        isHeld = true
        dismissTask?.cancel()
        dismissTask = nil
        startHoldWatchdog()
    }

    /// Hover enter/leave come from several views (notch, hit panel, live
    /// activity) and a leave can be lost when one of them is torn down under
    /// the pointer. A banner stuck "held" never expires and every later
    /// notification queues behind it — so verify the pointer is really there.
    private func startHoldWatchdog() {
        guard holdWatchdog == nil else { return }
        holdWatchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                guard self.isHeld else { break }
                if !Self.pointerIsNearNotch() {
                    self.holdWatchdog = nil
                    self.release(after: 1)
                    return
                }
            }
            self?.holdWatchdog = nil
        }
    }

    /// The notch, the dropped banner under it, and the open notch.
    private static func pointerIsNearNotch() -> Bool {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.contains { screen in
            let frame = screen.frame
            let region = CGRect(x: frame.midX - 380, y: frame.maxY - 380, width: 760, height: 380)
            return region.contains(pointer)
        }
    }

    func release(after delay: TimeInterval = 2) {
        isHeld = false
        holdWatchdog?.cancel()
        holdWatchdog = nil
        guard let current = active else { return }
        scheduleDismiss(after: delay, for: current.id)
    }

    /// Bring the next waiting notification to the front, sending the current
    /// one to the back of the line (the stack's "next" control).
    func rotate() {
        guard isHeld, let next = queue.first(where: { $0.notification != nil }) else { return }
        queue.removeAll { $0.id == next.id }
        if let current = active { queue.append(current) }
        show(next)
    }

    // MARK: Internals

    private func enqueue(_ banner: NotchBanner) {
        queue.append(banner)
        queue.sort { lhs, rhs in
            lhs.priority != rhs.priority ? lhs.priority > rhs.priority : lhs.submittedAt < rhs.submittedAt
        }
        while queue.count > queueLimit, let lowest = queue.last?.priority {
            // Lose the oldest of the least important.
            if let victim = queue.firstIndex(where: { $0.priority == lowest }) {
                queue.remove(at: victim)
            }
        }
    }

    private func show(_ banner: NotchBanner) {
        promoteTask?.cancel()
        promoteTask = nil
        shownAt = Date()
        active = banner
        switch banner.content {
        case .device: NotchFeedback.post(.deviceConnect)
        case .notification: NotchFeedback.post(.notification)
        case .custom: break
        }
        if !isHeld {
            scheduleDismiss(after: remainingTime(for: banner, restart: true), for: banner.id)
        }
    }

    private func ensurePromotion() {
        guard promoteTask == nil else { return }
        let wait = max(0.05, gapUntil.timeIntervalSinceNow)
        promoteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.promoteTask = nil
            guard self.active == nil else { return }
            self.queue.removeAll { Date().timeIntervalSince($0.submittedAt) > self.staleAfter }
            guard !self.queue.isEmpty else { return }
            self.show(self.queue.removeFirst())
        }
    }

    /// Seconds the active banner should still stay on screen.
    private func remainingTime(for banner: NotchBanner, restart: Bool) -> TimeInterval {
        let full = banner.duration ?? Defaults[.notificationDisplayDuration]
        let elapsed = restart ? 0 : Date().timeIntervalSince(shownAt)
        let total = max(queue.isEmpty ? full : min(full, backlogVisible), minimumVisible)
        return max(total - elapsed, 0.2)
    }

    private func scheduleDismiss(after delay: TimeInterval, for id: String? = nil) {
        let token = id ?? active?.id
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.active?.id == token else { return }
            self.dismissActive()
        }
    }
}
