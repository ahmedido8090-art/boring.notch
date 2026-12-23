//
//  ActivityPriority.swift
//  boringNotch
//
//  When several things want the closed notch at once — a notification, a
//  download, the music — this decides which one is in front. The user can
//  reorder the kinds; ties keep the order they arrived in.
//

import Defaults
import Foundation

enum ActivityKind: String, CaseIterable, Identifiable, Defaults.Serializable {
    case notification, download, music

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notification: String(localized: "Notifications")
        case .download: String(localized: "Downloads and transfers")
        case .music: String(localized: "Music")
        }
    }

    var symbol: String {
        switch self {
        case .notification: "bell.badge"
        case .download: "arrow.down.circle"
        case .music: "music.note"
        }
    }

    /// Front first. A notification interrupts, a download informs, music is the backdrop.
    static let defaultOrder: [ActivityKind] = [.notification, .download, .music]
}

enum ActivityPriority {
    /// Repairs a stored order: drops unknown or duplicate kinds and appends any that are missing.
    static func normalized(_ order: [ActivityKind]) -> [ActivityKind] {
        var seen = Set<ActivityKind>()
        let kept = order.filter { seen.insert($0).inserted }
        return kept + ActivityKind.defaultOrder.filter { !seen.contains($0) }
    }

    /// Sorts by the user's order; items of the same kind keep their relative order.
    static func sorted<T>(_ items: [T], order: [ActivityKind], kind: (T) -> ActivityKind) -> [T] {
        let ranks = Dictionary(uniqueKeysWithValues: normalized(order).enumerated().map { ($1, $0) })
        return items.enumerated()
            .sorted { lhs, rhs in
                let l = ranks[kind(lhs.element)] ?? .max
                let r = ranks[kind(rhs.element)] ?? .max
                return l != r ? l < r : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

extension LiveActivityItem {
    var kind: ActivityKind {
        switch self {
        case .notification: .notification
        case .download: .download
        case .music: .music
        }
    }
}

extension Defaults.Keys {
    static let activityPriority = Key<[ActivityKind]>("activityPriority", default: ActivityKind.defaultOrder)
}
