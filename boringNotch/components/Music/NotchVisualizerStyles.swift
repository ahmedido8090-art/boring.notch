//
//  NotchVisualizerStyles.swift
//  boringNotch
//
//  The visualizer and lyric style choices shown in Settings.
//

import AppKit
import Defaults
import SwiftUI

enum NotchVisualizerStyle: String, CaseIterable, Identifiable, Defaults.Serializable {
    case bars
    case dots
    case wave
    case liquid
    case radial
    case mirror
    case pulseRings
    case oscilloscope
    case particles
    case aurora
    case ledStack
    case heartbeat

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .bars: String(localized: "Bars")
        case .dots: String(localized: "Dots")
        case .wave: String(localized: "Wave")
        case .liquid: String(localized: "Liquid")
        case .radial: String(localized: "Radial fan")
        case .mirror: String(localized: "Mirror")
        case .pulseRings: String(localized: "Pulse rings")
        case .oscilloscope: String(localized: "Oscilloscope")
        case .particles: String(localized: "Sparks")
        case .aurora: String(localized: "Aurora")
        case .ledStack: String(localized: "LED stack")
        case .heartbeat: String(localized: "Heartbeat")
        }
    }
}

enum NotchLyricStyle: String, CaseIterable, Identifiable, Defaults.Serializable {
    /// A colour fill sweeps across the line in time with how long it lasts.
    case karaoke
    /// Letters type in one by one behind a small cursor.
    case typewriter
    /// Old line slides up and out as the new one slides up from below.
    case carousel
    /// Lines fade in from a blur and drift up.
    case fade

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .karaoke: String(localized: "Karaoke fill")
        case .typewriter: String(localized: "Typewriter")
        case .carousel: String(localized: "Slide carousel")
        case .fade: String(localized: "Fade")
        }
    }

    /// Styles that keep a line up until the next one replaces it, rather than fading it
    /// out just before.
    var holdsUntilNextLine: Bool { self == .karaoke || self == .carousel }
}
