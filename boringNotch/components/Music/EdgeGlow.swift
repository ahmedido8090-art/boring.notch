//
//  EdgeGlow.swift
//  boringNotch
//
//  An optional soft glow along the top of the notch screen, in the album's
//  colours, that swells with the beat. A click-through panel: it never takes
//  mouse or key events.
//
//  Safety: the glow's strength is slew-limited (a full swing takes at least
//  ~150 ms), so even a fast track can't flash it more than about 3 times a
//  second, and it never runs while "Reduce Motion" is on or the battery saver
//  is active.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class EdgeGlowController {
    static let shared = EdgeGlowController()

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    static let height: CGFloat = 130

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let music = MusicManager.shared
        Publishers.CombineLatest4(
            Defaults.publisher(.notchVisualizerEdgeGlow).map(\.newValue).prepend(Defaults[.notchVisualizerEdgeGlow]),
            music.$isPlaying,
            AudioCaptureManager.shared.$isCapturing,
            PerformanceGovernor.shared.$saving
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] enabled, playing, capturing, saving in
            #if DEBUG
            if UserDefaults.standard.string(forKey: "debugGlowColor") != nil { self?.update(visible: true); return }
            #endif
            self?.update(visible: enabled && playing && capturing && !saving && !NotchAccessibility.reduceMotion)
        }
        .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in self?.reposition() }
            .store(in: &cancellables)
        Defaults.publisher(.notchVisualizerGlowAllScreens)
            .sink { [weak self] _ in self?.layout() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.reposition() }
            .store(in: &cancellables)
    }

    private var targetScreens: [NSScreen] {
        if Defaults[.notchVisualizerGlowAllScreens] { return NSScreen.screens }
        return [NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main].compactMap { $0 }
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private var visible = false

    private func update(visible: Bool) {
        self.visible = visible
        layout()
    }

    private func layout() {
        guard visible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panels.values.forEach { $0.orderOut(nil) }
            panels.removeAll()
            return
        }
        let screens = targetScreens
        let wanted = Set(screens.map(Self.displayID))
        for (id, panel) in panels where !wanted.contains(id) {
            panel.orderOut(nil)
            panels[id] = nil
        }
        for screen in screens {
            let id = Self.displayID(screen)
            let panel = panels[id] ?? makePanel()
            panels[id] = panel
            panel.setFrame(frame(on: screen), display: true)
            panel.orderFrontRegardless()
        }
    }

    private func reposition() { layout() }

    private func frame(on screen: NSScreen) -> NSRect {
        NSRect(x: screen.frame.minX, y: screen.frame.maxY - Self.height, width: screen.frame.width, height: Self.height)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: EdgeGlowRoot())
        return panel
    }
}

/// The glow, softened at night.
private struct EdgeGlowRoot: View {
    @ObservedObject private var night = NightModeClock.shared
    var body: some View { EdgeGlowView().opacity(night.factor) }
}

private struct EdgeGlowView: View {
    @ObservedObject private var music = MusicManager.shared
    @State private var smoother = Smoother()

    var body: some View {
        let colors = Self.colors(music)
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let pulse = NotchPulse.shared
            let beat = Self.simulated(smoother.step(to: Double(pulse.breath), at: timeline.date))
            // Fast songs glow a little stronger, slow ones calmer (60 bpm → 0.75, 150 bpm → 1.15).
            let mood = pulse.bpm > 0 ? 0.75 + 0.4 * min(max((Double(pulse.bpm) - 60) / 90, 0), 1) : 1
            let drop = Double(pulse.drop)
            let flash = max(0, 1 - timeline.date.timeIntervalSince(pulse.notificationFlashAt) / 0.9)
            let reach = 1 + 0.35 * drop

            ZStack(alignment: .top) {
                // The curtain: the album colour, brightest at the top centre, with every edge
                // (bottom, left, right) falling to exactly zero along smooth curves.
                Self.curtain(colors.primary, peak: Self.peak(colors.primary) * mood * (0.6 + 0.4 * beat + 0.3 * drop))
                    .mask(Self.horizontalFade)
                // A softer hot spot above the notch, in the second colour. Elliptical, so it has
                // no straight sides to show.
                EllipticalGradient(
                    stops: Self.ellipseStops(colors.secondary, peak: Self.peak(colors.secondary) * 1.25 * beat * mood),
                    center: .top, startRadiusFraction: 0, endRadiusFraction: 0.4 * reach)
                // The drop colour and a notification flash ride on top of both.
                EllipticalGradient(
                    stops: Self.ellipseStops(colors.accent, peak: 0.55 * max(drop, flash * 0.8)),
                    center: .top, startRadiusFraction: 0, endRadiusFraction: 0.5)
            }
            .allowsHitTesting(false)
        }
    }

    /// In debug builds a preset test colour also simulates a loud beat, for screenshots.
    private static func simulated(_ beat: Double) -> Double {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "debugGlowColor") != nil { return 0.9 }
        #endif
        return beat
    }

    private static func colors(_ music: MusicManager) -> (primary: NSColor, secondary: NSColor, accent: NSColor) {
        #if DEBUG
        if let hex = UserDefaults.standard.string(forKey: "debugGlowColor"), let value = UInt32(hex, radix: 16) {
            let color = NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
            return (color, color, color)
        }
        #endif
        let primary = music.vibrantColor ?? music.avgColor
        let secondary = music.vibrantSecondaryColor ?? primary
        let accent = music.artworkProfile.map { NSColor(srgbRed: $0.accent.r, green: $0.accent.g, blue: $0.accent.b, alpha: 1) } ?? secondary
        return (primary, secondary, accent)
    }

    /// Light colours show edges more readily than dark ones, so they get less opacity.
    private static func peak(_ color: NSColor) -> Double {
        let rgb = color.usingColorSpace(.sRGB) ?? .white
        let luma = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return 0.55 * (1 - 0.5 * Double(luma))
    }

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Gaussian-like falloff that is exactly 0 at t = 1.
    private static func falloff(_ t: Double) -> Double {
        exp(-3.0 * t * t) * (1 - smoothstep(0.55, 1, t))
    }

    /// Top → bottom curtain.
    private static func curtain(_ color: NSColor, peak: Double) -> some View {
        let swiftColor = Color(nsColor: color)
        let stops = (0...24).map { i -> Gradient.Stop in
            let t = Double(i) / 24
            return .init(color: swiftColor.opacity(peak * falloff(t)), location: t)
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    private static func ellipseStops(_ color: NSColor, peak: Double) -> [Gradient.Stop] {
        let swiftColor = Color(nsColor: color)
        return (0...24).map { i -> Gradient.Stop in
            let t = Double(i) / 24
            return .init(color: swiftColor.opacity(peak * falloff(t)), location: t)
        }
    }

    /// Full in the middle of the screen, easing to 0 at both ends (no seam where the panel stops).
    private static var horizontalFade: some View {
        let stops = (0...24).map { i -> Gradient.Stop in
            let u = Double(i) / 24
            let distance = abs(u - 0.5) * 2
            return .init(color: .black.opacity(1 - smoothstep(0.25, 1, distance)), location: u)
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }

    /// Slew-limited follow of the beat (see the file comment). A reference type so
    /// updating it every frame doesn't invalidate the view.
    private final class Smoother {
        private var level = 0.0
        private var last = Date()

        func step(to target: Double, at date: Date) -> Double {
            let dt = min(0.1, max(0, date.timeIntervalSince(last)))
            last = date
            let maxChange = 6.5 * dt
            level += min(max(target - level, -maxChange), maxChange)
            return level
        }
    }
}
