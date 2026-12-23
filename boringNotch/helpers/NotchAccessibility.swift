//
//  NotchAccessibility.swift
//  boringNotch
//
//  Reduce motion, reduce transparency and increase contrast. Each follows the
//  system setting unless the user has chosen a side in the notch's own
//  settings, so someone who wants calm motion in just this app can have it.
//

import AppKit
import Defaults
import SwiftUI

enum AccessibilityOverride: String, CaseIterable, Identifiable, Defaults.Serializable {
    case system, on, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: String(localized: "Follow system")
        case .on: String(localized: "Always")
        case .off: String(localized: "Never")
        }
    }

    /// Resolves the choice against what the system says.
    func resolve(system: Bool) -> Bool {
        switch self {
        case .system: system
        case .on: true
        case .off: false
        }
    }
}

enum NotchAccessibility {
    static var reduceMotion: Bool {
        Defaults[.reduceMotionOverride].resolve(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    static var reduceTransparency: Bool {
        Defaults[.reduceTransparencyOverride].resolve(system: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    }

    static var increaseContrast: Bool {
        Defaults[.increaseContrastOverride].resolve(system: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }

    /// An animation that becomes a short fade when motion is reduced.
    static func animation(_ animation: Animation) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : animation
    }

    /// Secondary text opacity, raised when contrast is increased.
    static func secondaryOpacity(_ normal: Double) -> Double {
        increaseContrast ? min(1, normal + 0.25) : normal
    }

    /// Posted when any of the three system settings changes.
    static let systemChanged = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
}

extension Defaults.Keys {
    static let reduceMotionOverride = Key<AccessibilityOverride>("reduceMotionOverride", default: .system)
    static let reduceTransparencyOverride = Key<AccessibilityOverride>("reduceTransparencyOverride", default: .system)
    static let increaseContrastOverride = Key<AccessibilityOverride>("increaseContrastOverride", default: .system)
}
