//
//  NotchTools.swift
//  boringNotch
//
//  The Tools tab's buttons: one per feature, so nothing has to be hunted for in Settings. This file is
//  only the list and the rules for it (pure, tested); ToolsPanelView draws and runs them.
//

import Defaults
import Foundation

struct NotchTool: Identifiable, Equatable {
    enum Action: Equatable {
        /// Runs a Search command (QR, send to iPhone, pin).
        case command(SearchCommand.Kind)
        case openTab(NotchTab)
        case settings(SettingsTab)
        /// Flips the feature itself on or off.
        case toggle
        case eyeBreakNow
        case lowPowerMode
        /// Opens the PC card in the tab (or the PC settings when nothing is set up yet).
        case openPC
    }

    let id: String
    let title: String
    let symbol: String
    /// What the button does, in a few words.
    let hint: String
    /// The feature it belongs to. When this is off the button is dimmed and tapping it turns the feature on first.
    var feature: FeatureFlag?
    let action: Action
}

enum NotchToolCatalog {
    static let all: [NotchTool] = [
        .init(id: "search", title: String(localized: "Search"), symbol: "magnifyingglass", hint: String(localized: "Files, clipboard, lyrics"),
              feature: .universalSearch, action: .openTab(.search)),
        .init(id: "pin", title: String(localized: "Pin this song"), symbol: "pin", hint: String(localized: "Keep it in Search"),
              feature: .pinning, action: .command(.pinCurrentTrack)),
        .init(id: "qr-make", title: String(localized: "QR code"), symbol: "qrcode", hint: String(localized: "From what you copied"),
              feature: .qrTools, action: .command(.qrFromClipboard)),
        .init(id: "qr-scan", title: String(localized: "Read a QR"), symbol: "qrcode.viewfinder", hint: String(localized: "From a copied image"),
              feature: .qrTools, action: .command(.scanClipboardQR)),
        .init(id: "to-phone", title: String(localized: "Send to iPhone"), symbol: "paperplane", hint: String(localized: "Your clipboard, as a message"),
              feature: .messageToSelf, action: .command(.sendClipboardToPhone)),
        .init(id: "eyes", title: String(localized: "Rest your eyes"), symbol: "eye", hint: String(localized: "20-20-20 reminder"),
              feature: .eyeBreaks, action: .eyeBreakNow),
        .init(id: "low-power", title: String(localized: "Low Power Mode"), symbol: "bolt.badge.clock", hint: String(localized: "Asks for your password"),
              feature: .lowPowerToggle, action: .lowPowerMode),
        .init(id: "night", title: String(localized: "Night dimming"), symbol: "moon.stars", hint: String(localized: "Softer glow in the evening"),
              feature: .nightMode, action: .toggle),
        .init(id: "privacy", title: String(localized: "Walk-away dimming"), symbol: "sun.min", hint: String(localized: "Uses the camera when you are idle"),
              feature: .proximity, action: .settings(.comfort)),
        .init(id: "haptics", title: String(localized: "Haptics"), symbol: "hand.tap", hint: String(localized: "Taps on the trackpad"),
              feature: .hapticFeedback, action: .toggle),
        .init(id: "sounds", title: String(localized: "Sounds"), symbol: "speaker.wave.2", hint: String(localized: "Soft sound effects"),
              feature: .soundEffects, action: .toggle),
        .init(id: "pc", title: String(localized: "My PC"), symbol: "display", hint: String(localized: "See and control it"),
              feature: nil, action: .openPC),
        .init(id: "watch", title: String(localized: "Apple Watch"), symbol: "applewatch", hint: String(localized: "Pairing address and code"),
              feature: .watchBridge, action: .settings(.watch)),
        .init(id: "layout", title: String(localized: "Layout"), symbol: "rectangle.3.group", hint: String(localized: "Reorder and presets"),
              feature: nil, action: .settings(.layout)),
        .init(id: "features", title: String(localized: "All features"), symbol: "switch.2", hint: String(localized: "Turn things on or off"),
              feature: nil, action: .settings(.features)),
        .init(id: "diagnostics", title: String(localized: "Fix problems"), symbol: "stethoscope", hint: String(localized: "Missing permissions"),
              feature: nil, action: .settings(.diagnostics)),
        .init(id: "overview", title: String(localized: "What's new"), symbol: "sparkles", hint: String(localized: "Everything we added"),
              feature: nil, action: .settings(.overview)),
    ]

    /// The buttons to show, in the saved order. Unknown ids are ignored and buttons added later land at the end, so an old saved order keeps working.
    static func arranged(order: [String], hidden: [String], from catalog: [NotchTool] = all) -> [NotchTool] {
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        var seen = Set<String>()
        var result: [NotchTool] = []
        for id in order where byID[id] != nil && seen.insert(id).inserted { result.append(byID[id]!) }
        for tool in catalog where seen.insert(tool.id).inserted { result.append(tool) }
        return result.filter { !hidden.contains($0.id) }
    }

    /// Moves `id` to sit where `target` is.
    static func moved(_ order: [String], _ id: String, before target: String) -> [String] {
        guard id != target, let from = order.firstIndex(of: id) else { return order }
        var result = order
        result.remove(at: from)
        let to = result.firstIndex(of: target) ?? result.count
        result.insert(id, at: to)
        return result
    }

    /// Whether the button's feature is on (buttons with no feature are always live).
    static func isLive(_ tool: NotchTool, flags isEnabled: (FeatureFlag) -> Bool = { $0.isEnabled }) -> Bool {
        tool.feature.map(isEnabled) ?? true
    }

    /// Tapping a dimmed button turns its feature on. Buttons that are only shortcuts to a settings page, and
    /// toggles, handle that themselves, so this says whether a tap should switch the feature on *before* acting.
    static func enablesFeatureFirst(_ tool: NotchTool, flags isEnabled: (FeatureFlag) -> Bool = { $0.isEnabled }) -> Bool {
        guard let feature = tool.feature, !isEnabled(feature) else { return false }
        return tool.action != .toggle
    }
}

extension Defaults.Keys {
    /// The Tools tab's own arrangement (edit mode): order, buttons taken out, and buttons made wide.
    static let toolsOrder = Key<[String]>("toolsOrder", default: [])
    static let toolsHidden = Key<[String]>("toolsHidden", default: [])
    static let toolsWide = Key<[String]>("toolsWide", default: [])
    /// Set once the Tools tab has been opened, which clears its "new" dot.
    static let toolsTabSeen = Key<Bool>("toolsTabSeen", default: false)
}
