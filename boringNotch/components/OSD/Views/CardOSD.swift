//
//  CardOSD.swift
//  boringNotch
//
//  The "Card" look of the volume / brightness overlay: a floating glass card
//  in the lower middle of the screen with a big icon, a slim bar and a large
//  number, lit from behind by a soft glow in the album's colour. It is its own
//  click-through panel, so it doesn't use the notch at all.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class CardOSDController {
    static let shared = CardOSDController()

    private var panel: NSPanel?
    private let model = CardOSDModel()
    private var cancellables = Set<AnyCancellable>()
    private var hideTask: Task<Void, Never>?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        BoringViewCoordinator.shared.$sneakPeekStates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] states in self?.sync(states) }
            .store(in: &cancellables)
    }

    private func sync(_ states: [String: SneakPeekState]) {
        guard Defaults[.osdStyle] == .card, Defaults[.osdReplacement] else { return hide() }
        guard let (uuid, state) = states.first(where: { $0.value.show && Self.handles($0.value.type) }) else { return hide() }
        let screen = NSScreen.screens.first { $0.displayUUID == uuid } ?? NSScreen.main
        guard let screen else { return }
        model.type = state.type
        model.icon = state.icon
        model.accent = state.accent
        model.fine = Defaults[.optionKeyAction] == .fineSteps && NSEvent.modifierFlags.contains(.option)
        withAnimation(.smooth(duration: 0.18)) { model.value = state.value }
        show(on: screen)
    }

    static func handles(_ type: SneakContentType) -> Bool {
        type == .volume || type == .brightness || type == .backlight || type == .mic
    }

    private func show(on screen: NSScreen) {
        hideTask?.cancel()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Much bigger than the card, so the glow fades out completely before the panel's edge.
        let size = CardOSDView.panelSize
        let frame = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.16 - (size.height - 230) / 2, width: size.width, height: size.height)
        panel.setFrame(frame, display: false)
        if !panel.isVisible { model.visible = false; panel.orderFrontRegardless() }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { model.visible = true }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        hideTask?.cancel()
        guard let panel, panel.isVisible, model.visible else { return }
        withAnimation(.easeIn(duration: 0.22)) { model.visible = false }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.3))
            guard let self, !self.model.visible else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: CardOSDView(model: model))
        return panel
    }
}

@MainActor
final class CardOSDModel: ObservableObject {
    @Published var type: SneakContentType = .volume
    @Published var value: CGFloat = 0
    @Published var icon = ""
    @Published var accent: Color?
    @Published var fine = false
    @Published var visible = false
}

private struct CardOSDView: View {
    static let panelSize = CGSize(width: 620, height: 500)

    @ObservedObject var model: CardOSDModel
    @ObservedObject private var music = MusicManager.shared

    private var tint: Color {
        if let accent = model.accent { return accent }
        if model.type == .volume, music.isPlaying, Defaults[.playerColorTinting] {
            return Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.6)
        }
        if model.type == .brightness { return Color(red: 1, green: 0.8, blue: 0.4) }
        return Color.effectiveAccent
    }

    private var symbol: String {
        if !model.icon.isEmpty { return model.icon }
        switch model.type {
        case .volume: return AudioOutputRouteResolver.shared.volumeSymbol(for: model.value)
        case .brightness: return model.value < 0.3 ? "sun.min.fill" : "sun.max.fill"
        case .backlight: return model.value > 0.5 ? "light.max" : "light.min"
        default: return model.value > 0 ? "mic.fill" : "mic.slash.fill"
        }
    }

    var body: some View {
        ZStack {
            // A long, eased falloff that reaches exactly zero well inside the panel: no blur layer
            // (which gets clipped at its bounds) and no visible edge.
            Rectangle()
                .fill(EllipticalGradient(
                    stops: (0...12).map { i -> Gradient.Stop in
                        let t = Double(i) / 12
                        let fade = exp(-3.2 * t * t) * (1 - smoothstep(0.6, 1, t))
                        return .init(color: tint.opacity(0.5 * fade), location: t)
                    },
                    center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                .frame(width: Self.panelSize.width, height: Self.panelSize.height)
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 46)
                if model.type == .mic {
                    Text(model.value > 0 ? "Mic on" : "Mic muted")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                } else {
                    Text(Int((model.value * 100).rounded()), format: .number)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(value: Double(model.value)))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(tint).frame(width: max(6, 120 * model.value))
                    }
                    .frame(width: 120, height: 5)
                    Text(model.fine ? "FINE STEPS" : " ")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(1)
                        .foregroundStyle(tint)
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 22)
            .frame(width: 168)
            .background(
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(NotchAccessibility.reduceTransparency ? AnyShapeStyle(Color(white: 0.1)) : AnyShapeStyle(.ultraThinMaterial))
                    .environment(\.colorScheme, .dark)
                    .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(.white.opacity(NotchAccessibility.increaseContrast ? 0.5 : 0.14), lineWidth: NotchAccessibility.increaseContrast ? 2 : 1))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            )
        }
        .scaleEffect(model.visible || NotchAccessibility.reduceMotion ? 1 : 0.9)
        .opacity(model.visible ? 1 : 0)
        .frame(width: Self.panelSize.width, height: Self.panelSize.height)
    }

    private func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
