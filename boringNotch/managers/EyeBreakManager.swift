//
//  EyeBreakManager.swift
//  boringNotch
//
//  The 20-20-20 rule: every 20 minutes of screen time, look at something 20 feet away
//  for 20 seconds. Time only counts while you are actually using the Mac, and a natural
//  pause (you stepped away, or were idle for a while) counts as the break, so it never
//  nags right after you came back. Posture reminders are optional and use the same clock.
//

import AppKit
import Defaults
import Foundation

/// The decision logic, with no clock or UI of its own. Pure, so it is tested.
struct EyeBreakScheduler {
    enum Event: Equatable { case lookAway(seconds: Int), backFromBreak, posture }

    var interval: TimeInterval = 20 * 60
    var breakLength: TimeInterval = 20
    /// Idle longer than this pauses the clock (reading or watching still counts, so only a real pause stops it).
    var idleThreshold: TimeInterval = 60
    /// Idle this long counts as a break you already took.
    var freeBreakIdle: TimeInterval = 180
    var postureInterval: TimeInterval? = nil

    private(set) var activeSeconds: TimeInterval = 0
    private(set) var postureSeconds: TimeInterval = 0
    private(set) var onBreakFor: TimeInterval?

    /// Advance by `dt` seconds of wall time, given how long the Mac has been idle.
    mutating func tick(dt: TimeInterval, idle: TimeInterval) -> [Event] {
        var events: [Event] = []
        if var remaining = onBreakFor {
            remaining += dt
            if remaining >= breakLength {
                onBreakFor = nil
                events.append(.backFromBreak)
            } else {
                onBreakFor = remaining
            }
            return events
        }
        if idle >= freeBreakIdle {
            // You already looked away for long enough: a free break.
            activeSeconds = 0
            postureSeconds = 0
            return events
        }
        guard idle < idleThreshold else { return events }
        activeSeconds += dt
        postureSeconds += dt
        if activeSeconds >= interval {
            activeSeconds = 0
            onBreakFor = 0
            events.append(.lookAway(seconds: Int(breakLength)))
        } else if let postureInterval, postureSeconds >= postureInterval {
            postureSeconds = 0
            events.append(.posture)
        }
        return events
    }

    mutating func reset() {
        activeSeconds = 0
        postureSeconds = 0
        onBreakFor = nil
    }

    /// Minutes of use until the next look-away, rounded up, for the settings page.
    var minutesUntilBreak: Int { max(0, Int(((interval - activeSeconds) / 60).rounded(.up))) }
}

@MainActor
final class EyeBreakManager: ObservableObject {
    static let shared = EyeBreakManager()

    private var scheduler = EyeBreakScheduler()
    private var timer: Timer?
    private var lastTick = Date()
    @Published private(set) var minutesUntilBreak = 20

    func refresh() {
        let wanted = FeatureFlag.eyeBreaks.isEnabled
        if wanted, timer == nil {
            lastTick = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } else if !wanted {
            timer?.invalidate()
            timer = nil
            scheduler.reset()
        }
        scheduler.interval = TimeInterval(Defaults[.eyeBreakMinutes] * 60)
        scheduler.postureInterval = Defaults[.postureReminders] ? TimeInterval(Defaults[.postureMinutes] * 60) : nil
    }

    private func tick() {
        let now = Date()
        // A long gap means the Mac slept; that isn't screen time.
        let dt = min(now.timeIntervalSince(lastTick), 30)
        lastTick = now
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        for event in scheduler.tick(dt: dt, idle: idle) { show(event) }
        minutesUntilBreak = scheduler.minutesUntilBreak
    }

    /// Shows the banner now, for the settings page's "Try it".
    func preview() { show(.lookAway(seconds: 20)) }

    private func show(_ event: EyeBreakScheduler.Event) {
        let banner: CustomBanner
        switch event {
        case .lookAway(let seconds):
            banner = CustomBanner(kind: .wellbeing, title: String(localized: "Rest your eyes"),
                                  subtitle: String(localized: "Look at something 20 feet away for \(seconds) seconds."), symbol: "eye")
        case .backFromBreak:
            banner = CustomBanner(kind: .wellbeing, title: String(localized: "Welcome back"), subtitle: String(localized: "Your eyes thank you."), symbol: "checkmark.circle")
        case .posture:
            banner = CustomBanner(kind: .wellbeing, title: String(localized: "Posture check"),
                                  subtitle: String(localized: "Sit back, drop your shoulders, and stretch."), symbol: "figure.stand")
        }
        var drop = NotchBanner(id: "wellbeing", content: .custom(banner), priority: .normal, duration: event == .backFromBreak ? 3 : 8, requeueIfPreempted: false)
        drop.silent = event == .backFromBreak
        NotchBannerCenter.shared.submit(drop)
    }
}

extension Defaults.Keys {
    static let eyeBreakMinutes = Key<Int>("eyeBreakMinutes", default: 20)
    static let postureReminders = Key<Bool>("postureReminders", default: false)
    static let postureMinutes = Key<Int>("postureMinutes", default: 45)
}
