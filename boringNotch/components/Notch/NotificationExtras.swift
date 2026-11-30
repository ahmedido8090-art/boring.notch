//
//  NotificationExtras.swift
//  boringNotch
//
//  Supporting pieces for the notification drop: Focus behaviour, per-app tint
//  colours, and "is this display being mirrored" detection.
//

import AppKit
import Defaults
import SwiftUI

enum NotificationFocusBehavior: String, CaseIterable, Identifiable, Defaults.Serializable {
    /// Still drops, but with no sound/haptic and the text hidden.
    case quiet
    /// Not shown at all while a Focus is on.
    case hide
    /// Ignore Focus.
    case normal

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .quiet: String(localized: "Show quietly")
        case .hide: String(localized: "Don't show")
        case .normal: String(localized: "Show normally")
        }
    }
}

@MainActor
enum NotificationTint {
    private static var cache: [String: Color?] = [:]

    /// Dominant vibrant colour of the app's icon, cached per bundle ID.
    static func color(for bundleID: String?) async -> Color? {
        guard let bundleID else { return nil }
        if let cached = cache[bundleID] { return cached }
        var result: Color?
        if let icon = appIconAsNSImage(for: bundleID),
           let vibrant = await icon.vibrantColors() {
            result = Color(nsColor: vibrant.primary)
        }
        cache[bundleID] = result
        return result
    }
}

enum DisplayMirroring {
    /// True while any display is part of a mirror set (AirPlay / projector /
    /// duplicated screens), i.e. other people may be looking at this content.
    static var isActive: Bool {
        NSScreen.screens.contains { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                return false
            }
            return CGDisplayIsInMirrorSet(id) != 0
        }
    }
}
