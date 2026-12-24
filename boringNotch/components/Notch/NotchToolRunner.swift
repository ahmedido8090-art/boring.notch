//
//  NotchToolRunner.swift
//  boringNotch
//
//  What a Tools button shows and does. Shared by the Tools tab and by Tools buttons placed on the home tab as widgets.
//

import Defaults
import SwiftUI

@MainActor
enum NotchToolRunner {
    /// A few words under the title for buttons that show state.
    static func state(of tool: NotchTool, battery: BatteryStatusViewModel, watch: WatchBridge, pc: PCLinkStatus) -> String? {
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

    static func run(_ tool: NotchTool, model: SearchPanelModel, battery: BatteryStatusViewModel, pc: PCLinkStatus,
                    note setNote: @escaping (String?) -> Void, showPC: @escaping () -> Void) {
        setNote(nil)
        let wasLive = NotchToolCatalog.isLive(tool)
        if NotchToolCatalog.enablesFeatureFirst(tool), let feature = tool.feature {
            feature.setEnabled(true)
            WatchBridge.shared.refresh()
            EyeBreakManager.shared.refresh()
            PresenceDimmer.shared.refresh()
            setNote(String(localized: "\(feature.title) is on"))
            // Features that need setup open their settings instead of failing silently.
            if tool.id == "to-phone", !HelperScripts.isValidRecipient(Defaults[.selfMessageRecipient]) { return SettingsWindowController.shared.show(tab: .extras) }
            if tool.id == "privacy" { return SettingsWindowController.shared.show(tab: .comfort) }
            if tool.id == "watch" { return SettingsWindowController.shared.show(tab: .watch) }
        }
        switch tool.action {
        case .command(let kind):
            model.run(SearchCommand(kind: kind, title: tool.title, symbol: tool.symbol))
        case .openTab(let tab):
            withAnimation(NotchAccessibility.animation(.smooth)) { BoringViewCoordinator.shared.currentView = tab.notchView }
        case .settings(let tab):
            SettingsWindowController.shared.show(tab: tab)
        case .toggle:
            if let feature = tool.feature {
                feature.setEnabled(!wasLive)
                NightModeClock.shared.refresh()
                setNote(wasLive ? String(localized: "\(tool.title) off") : String(localized: "\(tool.title) on"))
            }
        case .openPC:
            switch pc.state {
            case .off, .notPaired, .failed: SettingsWindowController.shared.show(tab: .pc)
            default: showPC()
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
}
