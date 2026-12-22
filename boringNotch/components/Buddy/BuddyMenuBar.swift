//
//  BuddyMenuBar.swift
//  boringNotch
//
//  Lets the buddy play along the whole menu bar. He lives in a transparent,
//  click-through panel that spans the notch screen's top edge; clicks on him
//  are noticed with a global mouse monitor (they still reach the menu bar).
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class BuddyMenuBarState: ObservableObject {
    @Published var notchWidth: CGFloat = 200
    @Published var barHeight: CGFloat = 32
    @Published var width: CGFloat = 1440
    @Published var music = false
    @Published var alert = false
    @Published var curious = false
    @Published var notchOpen = false
}

@MainActor
final class BuddyMenuBarController {
    static let shared = BuddyMenuBarController()

    private let state = BuddyMenuBarState()
    private let brain = BuddyBrain()
    private var panel: NSPanel?
    private var timer: Timer?
    private var grabTimer: Timer?
    private var grabPanel: NSPanel?
    private var dragMoved = false
    private var dragOffset = CGSize.zero
    private var dragStart = CGPoint.zero

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = 0.1
        grabTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateGrab() }
        }
        #if DEBUG
        DistributedNotificationCenter.default().addObserver(forName: .init("com.boringNotch.debug.renderaccessories"), object: nil, queue: .main) { _ in
            Task { @MainActor in
                let list = BuddyAccessory.allCases
                let view = Canvas { ctx, size in
                    for (i, acc) in list.enumerated() {
                        var c = ctx
                        BuddyPainter.draw(&c, brain: BuddyBrain(), center: CGPoint(x: 70 + CGFloat(i) * 140, y: 110), r: 42,
                                          body: BuddyColor.color(hex: Defaults[.buddyColor]), accessory: acc, time: 1, edgeY: nil)
                    }
                }
                .frame(width: CGFloat(list.count) * 140, height: 200)
                .background(Color.black)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                if let img = renderer.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("accessories.png"))
                }
            }
        }
        #endif
        #if DEBUG
        DistributedNotificationCenter.default().addObserver(forName: .init("com.boringNotch.debug.skin"), object: nil, queue: .main) { note in
            if let raw = note.object as? String { Defaults[.buddyAccessory] = raw }
        }
        for name in ["sleep", "read", "fish", "sit", "ball", "eat", "stretch", "spin", "hang", "dance", "code", "ability"] {
            DistributedNotificationCenter.default().addObserver(forName: .init("com.boringNotch.debug.pose.\(name)"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.brain.debugForce(name, seconds: 30) }
            }
        }
        #endif
        refresh()
    }

    private func notchScreen(_ vm: BoringViewModel) -> NSScreen? {
        vm.screenUUID.flatMap { NSScreen.screen(withUUID: $0) } ?? NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    private func refresh() {
        guard Defaults[.buddyEnabled], Defaults[.buddyMenuBar],
              let vm = NotchControl.manager?.primaryViewModel,
              let screen = notchScreen(vm),
              !vm.hideOnClosed || vm.notchState == .open
        else {
            panel?.orderOut(nil)
            return
        }

        let bar = min(max(screen.frame.maxY - screen.visibleFrame.maxY, 24), 40)
        let open = vm.notchState == .open
        state.barHeight = bar
        state.width = screen.frame.width
        state.notchOpen = open
        state.notchWidth = open ? vm.notchSize.width : closedPillWidth(vm)
        state.music = MusicManager.shared.isPlaying
        state.alert = NotchBannerCenter.shared.active != nil
        state.curious = vm.dropInteraction.anyDropZoneTargeting

        let r = min(max((bar - 4) / 3.1, 5), 9)
        let height = bar + r * 2.9 + 8
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if let notch = NSApp.windows.first(where: { $0 is BoringNotchSkyLightWindow }) {
            panel.level = notch.level
            panel.collectionBehavior = notch.collectionBehavior
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// What the closed notch really covers. Music (or a download) widens the
    /// black pill past the hardware notch, so the buddy has to treat that wider
    /// span as "behind the notch" or his bed ends up hidden under it.
    private func closedPillWidth(_ vm: BoringViewModel) -> CGFloat {
        let base = vm.closedNotchSize.width
        guard !vm.hideOnClosed else { return base }
        let h = vm.effectiveClosedNotchHeight == 0 ? 10 : vm.effectiveClosedNotchHeight
        let music = MusicManager.shared
        if BoringViewCoordinator.shared.musicLiveActivityEnabled, music.isPlaying || !music.isPlayerIdle {
            return base + 2 * max(0, h - 12) + 20 + 2 * liveActivityEdgeMargin + 2
        }
        if NotchBannerCenter.shared.active != nil { return base + 2 * max(0, h - 12) + 20 }
        return base
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .mainMenu + 2
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: BuddyMenuBarRoot(state: state, brain: brain))
        return panel
    }

    // MARK: Picking him up

    private var radius: CGFloat { min(max((state.barHeight - 4) / 3.1, 5), 9) }

    /// His body centre, measured down from the top of the screen.
    private func bodyCenterY() -> CGFloat {
        if brain.isHeld { return brain.heldY }
        let r = radius
        let h = state.barHeight
        let ground = h / 2 - r * 0.4
        let hang = h + r * 1.45
        let sit = h - r * 0.95
        return ground + (hang - ground) * brain.hangBlend + (sit - ground) * brain.lowerBlend
    }

    private func world() -> BuddyWorld {
        BuddyWorld(mode: .roam, width: state.width, height: state.barHeight, notchWidth: state.notchWidth, clearance: 0,
                   music: state.music, alert: state.alert, curious: false, reacts: Defaults[.buddyReactsToEvents],
                   canHang: !state.notchOpen, appMode: BuddyAppWatcher.shared.mode)
    }

    /// A small panel that sits exactly over him and takes the mouse (so a
    /// press on him grabs him instead of opening the menu underneath).
    private func updateGrab() {
        guard Defaults[.buddyClickable], let bar = panel, bar.isVisible else {
            grabPanel?.orderOut(nil)
            return
        }
        let r = radius
        let asleep = brain.pose == .sleep
        let visible = brain.isHeld || asleep || abs(brain.x) > state.notchWidth / 2 + r * 0.4
        guard visible else { grabPanel?.orderOut(nil); return }
        let cx = bar.frame.midX + brain.x
        let cy = bodyCenterY()
        let size = r * 3.6
        let width = asleep ? r * 4.2 : size
        let frame = CGRect(x: cx - width / 2, y: bar.frame.maxY - cy - size / 2, width: width, height: size)
        let grab = grabPanel ?? makeGrabPanel()
        grabPanel = grab
        grab.level = NSWindow.Level(rawValue: bar.level.rawValue + 1)
        grab.collectionBehavior = bar.collectionBehavior
        if grab.frame != frame { grab.setFrame(frame, display: false) }
        if !grab.isVisible { grab.orderFrontRegardless() }
    }

    private func makeGrabPanel() -> NSPanel {
        let panel = GrabPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let view = GrabView()
        view.onDown = { [weak self] in self?.pressBegan() }
        view.onDrag = { [weak self] in self?.pressMoved() }
        view.onUp = { [weak self] in self?.pressEnded() }
        panel.contentView = view
        return panel
    }

    private func pressBegan() {
        guard let bar = panel else { return }
        let m = NSEvent.mouseLocation
        dragMoved = false
        dragStart = m
        dragOffset = CGSize(width: (bar.frame.midX + brain.x) - m.x, height: bodyCenterY() - (bar.frame.maxY - m.y))
    }

    private func pressMoved() {
        guard let bar = panel else { return }
        let m = NSEvent.mouseLocation
        if !dragMoved {
            guard hypot(m.x - dragStart.x, m.y - dragStart.y) > 4 else { return }
            dragMoved = true
            brain.beginHold(x: brain.x, y: bodyCenterY())
        }
        let r = radius
        let x = m.x + dragOffset.width - bar.frame.midX
        let y = min(max((bar.frame.maxY - m.y) + dragOffset.height, r), state.barHeight + 90)
        brain.moveHold(x: x, y: y)
    }

    private func pressEnded() {
        if dragMoved {
            let hangs = brain.heldY > state.barHeight + radius * 0.4
            brain.endHold(world: world(), hangs: hangs)
        } else {
            brain.poke(now: Date.timeIntervalSinceReferenceDate, name: Defaults[.buddyName])
        }
        dragMoved = false
    }
}

private final class GrabPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class GrabView: NSView {
    var onDown: (() -> Void)?
    var onDrag: (() -> Void)?
    var onUp: (() -> Void)?
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onDown?() }
    override func mouseDragged(with event: NSEvent) { onDrag?() }
    override func mouseUp(with event: NSEvent) { onUp?() }
    // Nearly invisible, never fully clear: a view with no pixels can pass events through.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.01).setFill()
        dirtyRect.fill()
    }
}

private struct BuddyMenuBarRoot: View {
    @ObservedObject var state: BuddyMenuBarState
    let brain: BuddyBrain

    var body: some View {
        BuddyOverlay(
            mode: .roam,
            notchWidth: state.notchWidth,
            height: state.barHeight,
            clearance: 0,
            music: state.music,
            alert: state.alert,
            curious: state.curious,
            canHang: !state.notchOpen,
            sharedBrain: brain
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}
