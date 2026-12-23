//
//  NotchMotion.swift
//  boringNotch
//
//  How the notch moves. Standard is the original springs; Fluid is bouncier and
//  a little slower, like liquid settling. Reduced motion always wins and turns
//  every move into a short fade.
//

import Defaults
import SwiftUI

enum MotionStyle: String, CaseIterable, Identifiable, Defaults.Serializable {
    case standard, fluid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .fluid: String(localized: "Fluid")
        }
    }
}

enum NotchMotion {
    struct Spring: Equatable {
        var response: Double
        var damping: Double
    }

    /// The spring for opening or closing. Pure.
    static func spring(opening: Bool, style: MotionStyle, speed: Double) -> Spring {
        let speed = max(speed, 0.1)
        switch (style, opening) {
        case (.standard, true): return Spring(response: 0.42 / speed, damping: 0.8)
        case (.standard, false): return Spring(response: 0.45 / speed, damping: 1.0)
        case (.fluid, true): return Spring(response: 0.5 / speed, damping: 0.66)
        case (.fluid, false): return Spring(response: 0.5 / speed, damping: 0.86)
        }
    }

    /// The animation to use for a move, honouring reduced motion and the "no opening animation" setting.
    static func animation(opening: Bool) -> Animation {
        guard Defaults[.enableOpeningAnimation] else { return .linear(duration: 0) }
        if NotchAccessibility.reduceMotion { return .easeInOut(duration: 0.15) }
        let style: MotionStyle = FeatureFlag.fluidMotion.isEnabled ? Defaults[.motionStyle] : .standard
        let s = spring(opening: opening, style: style, speed: Defaults[.animationSpeedMultiplier])
        return .spring(response: s.response, dampingFraction: s.damping, blendDuration: 0)
    }

    /// How far a shelf item lifts when the pointer is over it.
    static func hoverScale(style: MotionStyle, reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 1 : (style == .fluid ? 1.08 : 1.03)
    }
}

extension Defaults.Keys {
    static let motionStyle = Key<MotionStyle>("motionStyle", default: .fluid)
}
