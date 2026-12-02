//
//  BannerHitPanel.swift
//  boringNotch
//
//  macOS routes mouse and scroll events that land below the closed notch to
//  whatever app is underneath — the notch window is click-through there even
//  though the drop is drawn in it. So hover, tap, drag and two-finger swipes
//  on a banner never arrived. This puts a nearly invisible panel exactly over
//  the pill that does receive them and hands them to `BannerInteraction`.
//

import AppKit
import Defaults
import SwiftUI

/// What the user is doing to the banner on screen. The drop host renders from
/// this; the hit panel feeds it.
@MainActor
final class BannerInteraction: ObservableObject {
    static let shared = BannerInteraction()

    /// Raw upward travel of a dismiss swipe, in points.
    @Published private(set) var swipeRaw: CGFloat = 0
    @Published private(set) var hovering = false
    @Published private(set) var tapCount = 0

    /// Upward travel that dismisses on release / immediately.
    static let release: CGFloat = 36
    static let commit: CGFloat = 64

    private var center: NotchBannerCenter { .shared }

    func setHover(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        if inside { center.hold() } else { center.release(after: 1.5) }
    }

    func tap() { tapCount += 1 }

    func swipeChanged(_ raw: CGFloat) {
        guard center.active != nil else { return }
        let wasBelow = swipeRaw < Self.release
        swipeRaw = raw
        if wasBelow, raw >= Self.release, Defaults[.notificationHaptic] {
            // Felt once when the swipe is far enough to count.
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if raw >= Self.commit { dismiss() }
    }

    func swipeEnded() {
        guard swipeRaw > 0 else { return }
        if swipeRaw >= Self.release {
            dismiss()
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { swipeRaw = 0 }
        }
    }

    func resetSwipe() { swipeRaw = 0 }

    private func dismiss() {
        center.dismissActive()
    }

    /// The pill is gone; the pointer that was over it no longer is.
    func reset() {
        swipeRaw = 0
        if hovering { hovering = false }
    }
}

private final class HitPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class BannerHitPanel {
    static let shared = BannerHitPanel()
    private var panel: NSPanel?

    /// `rect` is the pill's frame in `window`'s top-left-origin coordinates.
    func show(over window: NSWindow, rect: CGRect) {
        let screenRect = CGRect(
            x: window.frame.minX + rect.minX,
            y: window.frame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
        panel.collectionBehavior = window.collectionBehavior
        panel.setFrame(screenRect, display: false)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = HitPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = NSHostingView(rootView: BannerHitView())
        return panel
    }
}

private struct BannerHitView: View {
    var body: some View {
        // Not fully clear: a window with no visible pixels there would pass
        // events straight through again.
        RoundedRectangle(cornerRadius: 28)
            .fill(Color.black.opacity(0.01))
            .contentShape(RoundedRectangle(cornerRadius: 28))
            .onHover { BannerInteraction.shared.setHover($0) }
            .onTapGesture { BannerInteraction.shared.tap() }
            // Mouse drag up.
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { BannerInteraction.shared.swipeChanged(max(0, -$0.translation.height)) }
                    .onEnded { _ in BannerInteraction.shared.swipeEnded() }
            )
            // Two-finger swipe up (respects the app's gesture direction setting).
            .scrollPanGesture(direction: .up, threshold: 2) { travel, phase in
                if phase == .ended {
                    BannerInteraction.shared.swipeEnded()
                } else {
                    BannerInteraction.shared.swipeChanged(travel)
                }
            }
    }
}

/// Hands back the NSWindow a SwiftUI view lives in, as soon as it has one.
struct BannerWindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    private final class ReaderView: NSView {
        var onChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            DispatchQueue.main.async { [weak self] in self?.onChange?(window) }
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ReaderView)?.onChange = onChange
    }
}
