//
//  PCQuality.swift
//  Shared
//
//  How sharp or how light a shared screen is. Each side's encoder follows the choice of the side that is watching.
//

import Foundation

enum PCQuality: String, CaseIterable, Identifiable {
    case sharp, balanced, fast

    var id: String { rawValue }

    init(wire: Any?) { self = (wire as? String).flatMap(PCQuality.init(rawValue:)) ?? .balanced }

    var title: String {
        switch self {
        case .sharp: return String(localized: "Sharp")
        case .balanced: return String(localized: "Balanced")
        case .fast: return String(localized: "Fast")
        }
    }

    var detail: String {
        switch self {
        case .sharp: return String(localized: "Crisp text, uses the most network")
        case .balanced: return String(localized: "Good for most networks")
        case .fast: return String(localized: "Lightest: for weak Wi-Fi or slow links")
        }
    }

    /// The Mac's screen as sent to the PC.
    var macMaxHeight: Double { self == .fast ? 1080 : 1440 }
    var macBitsPerSecond: Int { switch self { case .sharp: return 24_000_000; case .balanced: return 14_000_000; case .fast: return 6_000_000 } }
    var framesPerSecond: Int { self == .fast ? 30 : 60 }
}
