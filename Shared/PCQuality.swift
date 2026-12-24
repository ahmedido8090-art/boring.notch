//
//  PCQuality.swift
//  Shared
//
//  How sharp or how light a shared screen is. Each side's encoder follows the choice of the side that is watching.
//

import Foundation

enum PCQuality: String, CaseIterable, Identifiable {
    case auto, sharp, balanced, fast

    var id: String { rawValue }

    /// What actually goes on the wire: the watching side picks a real level even when its setting is Auto.
    init(wire: Any?) {
        let parsed = (wire as? String).flatMap(PCQuality.init(rawValue:)) ?? .balanced
        self = parsed == .auto ? .balanced : parsed
    }

    /// The setting an encoder can use (Auto starts in the middle and is moved by `AutoQuality`).
    var resolved: PCQuality { self == .auto ? .balanced : self }

    var title: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .sharp: return String(localized: "Sharp")
        case .balanced: return String(localized: "Balanced")
        case .fast: return String(localized: "Fast")
        }
    }

    var detail: String {
        switch self {
        case .auto: return String(localized: "Picks the sharpest picture your network can keep up with")
        case .sharp: return String(localized: "Crisp text, uses the most network")
        case .balanced: return String(localized: "Good for most networks")
        case .fast: return String(localized: "Lightest: for weak Wi-Fi or slow links")
        }
    }

    /// The Mac's screen as sent to the PC.
    var macMaxHeight: Double { resolved == .fast ? 1080 : 1440 }
    var macBitsPerSecond: Int { switch resolved { case .sharp: return 24_000_000; case .fast: return 6_000_000; default: return 14_000_000 } }
    var framesPerSecond: Int { resolved == .fast ? 30 : 60 }
}
