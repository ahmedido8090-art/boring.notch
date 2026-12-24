//
//  FeatureFlags.swift
//  boringNotch
//
//  One switch per larger feature. A fresh install gets a short recommended
//  set; everything else is opt-in. Only the user's explicit choices are
//  stored, so changing a recommendation later reaches everyone who never
//  touched the switch.
//

import Defaults
import Foundation

enum FeatureFlag: String, CaseIterable, Identifiable {
    // Feel
    case hapticFeedback, soundEffects, fluidMotion
    // Layout and finding things
    case pinning, universalSearch
    // Media
    case videoAwareness, trackCrossfade, lyricsOffline
    // Files and clipboard
    case quickLook, imageTools, actionChips, openOnDrag
    // System
    case lowPowerToggle, nightMode, proximity
    // New
    case eyeBreaks, qrTools, messageToSelf, watchBridge

    var id: String { rawValue }

    /// Whether the feature is on until the user decides otherwise.
    var recommended: Bool {
        switch self {
        case .hapticFeedback, .fluidMotion, .pinning, .universalSearch, .videoAwareness, .trackCrossfade,
             .quickLook, .imageTools, .actionChips, .openOnDrag, .lowPowerToggle:
            true
        case .soundEffects, .lyricsOffline, .nightMode, .proximity, .eyeBreaks, .qrTools, .messageToSelf, .watchBridge:
            false
        }
    }

    var title: String {
        switch self {
        case .hapticFeedback: String(localized: "Haptic feedback")
        case .soundEffects: String(localized: "Sound effects")
        case .fluidMotion: String(localized: "Fluid motion")
        case .pinning: String(localized: "Pinning")
        case .universalSearch: String(localized: "Search everything")
        case .videoAwareness: String(localized: "Video and podcast awareness")
        case .trackCrossfade: String(localized: "Track cross-fade")
        case .lyricsOffline: String(localized: "Offline lyrics pack")
        case .quickLook: String(localized: "Quick Look previews")
        case .imageTools: String(localized: "Image tools")
        case .actionChips: String(localized: "Clipboard action chips")
        case .openOnDrag: String(localized: "Open when dragging a file")
        case .lowPowerToggle: String(localized: "Low Power Mode toggle")
        case .nightMode: String(localized: "Night mode")
        case .proximity: String(localized: "Walk-away dimming")
        case .eyeBreaks: String(localized: "Eye-break reminders")
        case .qrTools: String(localized: "QR scanner and generator")
        case .messageToSelf: String(localized: "Message to yourself")
        case .watchBridge: String(localized: "Apple Watch companion")
        }
    }

    var summary: String {
        switch self {
        case .hapticFeedback: String(localized: "Subtle trackpad taps when the notch opens, a track changes or a file lands.")
        case .soundEffects: String(localized: "Soft sounds for open, close, drop, copy and device connect.")
        case .fluidMotion: String(localized: "Springier open and close, and shelf items lift when you hover them.")
        case .pinning: String(localized: "Pin any item so it survives restarts and stays on top.")
        case .universalSearch: String(localized: "One search across shelf, clipboard, downloads and lyrics.")
        case .videoAwareness: String(localized: "Skip buttons, time left and end time for videos and podcasts.")
        case .trackCrossfade: String(localized: "Artwork and title morph between tracks.")
        case .lyricsOffline: String(localized: "Download lyrics ahead of time so they show without a network.")
        case .quickLook: String(localized: "Press space on a shelf item for a Quick Look preview.")
        case .imageTools: String(localized: "Resize, compress, strip metadata or convert from the drop zone.")
        case .actionChips: String(localized: "A copied phone number, address, tracking number or date offers an action.")
        case .openOnDrag: String(localized: "The notch opens by itself when you drag a file toward it.")
        case .lowPowerToggle: String(localized: "Turn Low Power Mode on or off from the battery menu (asks for your password).")
        case .nightMode: String(localized: "Dim the glow and visualizer in the evening or in Dark Mode.")
        case .proximity: String(localized: "Dim the screen when you step away from the Mac and brighten it as you come back, using the camera to see how far you are. Off by default.")
        case .eyeBreaks: String(localized: "A gentle 20-20-20 reminder to rest your eyes.")
        case .qrTools: String(localized: "Read a QR code from a copied image, or turn the clipboard into one.")
        case .messageToSelf: String(localized: "Send text or a link to your own iPhone.")
        case .watchBridge: String(localized: "Show what's playing on an Apple Watch app and control it.")
        }
    }

    var symbol: String {
        switch self {
        case .hapticFeedback: "hand.tap"
        case .soundEffects: "speaker.wave.2"
        case .fluidMotion: "wind"
        case .pinning: "pin"
        case .universalSearch: "magnifyingglass"
        case .videoAwareness: "play.rectangle"
        case .trackCrossfade: "square.on.square"
        case .lyricsOffline: "text.quote"
        case .quickLook: "eye"
        case .imageTools: "photo"
        case .actionChips: "sparkles.rectangle.stack"
        case .openOnDrag: "arrow.down.to.line"
        case .lowPowerToggle: "bolt.badge.clock"
        case .nightMode: "moon"
        case .proximity: "sun.min"
        case .eyeBreaks: "eye.trianglebadge.exclamationmark"
        case .qrTools: "qrcode"
        case .messageToSelf: "paperplane"
        case .watchBridge: "applewatch"
        }
    }

    /// The effective state given a set of explicit overrides.
    func isEnabled(overrides: [String: Bool]) -> Bool {
        overrides[rawValue] ?? recommended
    }

    var isEnabled: Bool { isEnabled(overrides: Defaults[.featureFlagOverrides]) }

    /// Stores the choice, or forgets it when it matches the recommendation.
    static func set(_ flag: FeatureFlag, enabled: Bool, in overrides: [String: Bool]) -> [String: Bool] {
        var result = overrides
        if enabled == flag.recommended {
            result.removeValue(forKey: flag.rawValue)
        } else {
            result[flag.rawValue] = enabled
        }
        return result
    }

    func setEnabled(_ enabled: Bool) {
        Defaults[.featureFlagOverrides] = Self.set(self, enabled: enabled, in: Defaults[.featureFlagOverrides])
    }
}

extension Defaults.Keys {
    /// Only flags the user changed from the recommendation.
    static let featureFlagOverrides = Key<[String: Bool]>("featureFlagOverrides", default: [:])
}
