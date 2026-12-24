//
//  ToolsPanelView.swift
//  boringNotch
//
//  The Tools tab: a grid of labelled buttons for the things the notch can do, so they can be found
//  and tried without opening Settings. A feature that is switched off shows dimmed; tapping it turns it on.
//

import Defaults
import SwiftUI

struct ToolsPanelView: View {
    @StateObject private var model = SearchPanelModel()
    @Default(.featureFlagOverrides) private var overrides
    @ObservedObject private var battery = BatteryStatusViewModel.shared
    @ObservedObject private var watch = WatchBridge.shared
    @ObservedObject private var pc = PCLinkClient.shared.status
    @State private var note: String?
    @State private var showPC = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: [GridItem(.fixed(58), spacing: 8), GridItem(.fixed(58), spacing: 8)], spacing: 8) {
                        ForEach(NotchToolCatalog.all) { tool in
                            ToolTile(tool: tool, live: NotchToolCatalog.isLive(tool) , state: state(of: tool)) { tapped(tool) }
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                )
                if showPC {
                    PCControlCard(onClose: { withAnimation(.smooth(duration: 0.2)) { showPC = false } })
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                } else if let qr = model.qrImage {
                    QRResultCard(image: qr, onCopied: { model.flash = String(localized: "Copied") }, onClose: { model.qrImage = nil })
                }
            }
            Text(model.flash ?? note ?? String(localized: "Tap a dimmed button to turn that feature on."))
                .font(.caption2)
                .foregroundStyle(model.flash != nil || note != nil ? Color.effectiveAccent : .white.opacity(0.4))
                .lineLimit(1)
                .task(id: model.flash) {
                    guard model.flash != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    model.flash = nil
                }
        }
        .padding(.horizontal, 8)
        .onAppear { Defaults[.toolsTabSeen] = true }
    }

    /// A few words under the title for buttons that show state.
    private func state(of tool: NotchTool) -> String? {
        guard NotchToolCatalog.isLive(tool) else { return String(localized: "Off") }
        switch tool.id {
        case "low-power": return battery.isInLowPowerMode ? String(localized: "On") : String(localized: "Off")
        case "night", "haptics", "sounds", "privacy": return String(localized: "On")
        case "watch": return watch.isRunning ? Defaults[.watchPairingCode] : nil
        case "pc":
            switch pc.state {
            case .connected: return pc.roundTripMs.map { String(localized: "Connected · \(Int($0.rounded())) ms") } ?? String(localized: "Connected")
            case .connecting: return String(localized: "Connecting…")
            case .paused: return String(localized: "Paused")
            case .notPaired: return String(localized: "Not paired")
            case .off: return String(localized: "Off")
            case .failed: return String(localized: "Can't reach it")
            }
        default: return nil
        }
    }

    private func tapped(_ tool: NotchTool) {
        note = nil
        let wasLive = NotchToolCatalog.isLive(tool)
        if NotchToolCatalog.enablesFeatureFirst(tool), let feature = tool.feature {
            feature.setEnabled(true)
            WatchBridge.shared.refresh()
            EyeBreakManager.shared.refresh()
            PresenceDimmer.shared.refresh()
            note = String(localized: "\(feature.title) is on")
            // Features that need setup open their settings instead of failing silently.
            if tool.id == "to-phone", !HelperScripts.isValidRecipient(Defaults[.selfMessageRecipient]) { return openSettings(.extras) }
            if tool.id == "privacy" { return openSettings(.comfort) }
            if tool.id == "watch" { return openSettings(.watch) }
        }
        switch tool.action {
        case .command(let kind):
            model.run(SearchCommand(kind: kind, title: tool.title, symbol: tool.symbol))
        case .openTab(let tab):
            withAnimation(NotchAccessibility.animation(.smooth)) { BoringViewCoordinator.shared.currentView = tab.notchView }
        case .settings(let tab):
            openSettings(tab)
        case .toggle:
            if let feature = tool.feature {
                feature.setEnabled(!wasLive)
                NightModeClock.shared.refresh()
                note = wasLive ? String(localized: "\(tool.title) off") : String(localized: "\(tool.title) on")
            }
        case .openPC:
            switch pc.state {
            case .off, .notPaired, .failed: openSettings(.pc)
            default: withAnimation(.smooth(duration: 0.25)) { showPC = true }
            }
        case .eyeBreakNow:
            EyeBreakManager.shared.preview()
        case .lowPowerMode:
            Task {
                let outcome = await LowPowerModeControl.set(enabled: !battery.isInLowPowerMode)
                if case .failed(let reason) = outcome { model.flash = reason }
            }
        }
    }

    private func openSettings(_ tab: SettingsTab) {
        SettingsWindowController.shared.show(tab: tab)
    }
}

private struct ToolTile: View {
    let tool: NotchTool
    let live: Bool
    let state: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                Text(tool.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                Text(state ?? tool.hint)
                    .font(.system(size: 8))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            .frame(width: 104, height: 58)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovering ? 0.2 : 0.11)))
            .overlay(alignment: .topTrailing) {
                if !live {
                    Image(systemName: "plus.circle.fill").font(.system(size: 10)).foregroundStyle(Color.effectiveAccent).padding(4)
                }
            }
            .opacity(live ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .onHover { hovering = $0 }
        .accessibilityLabel(tool.title)
        .accessibilityHint(live ? tool.hint : String(localized: "Turns this feature on"))
    }
}
