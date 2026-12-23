//
//  SettingsMigration.swift
//  boringNotch
//
//  Settings change shape over time: keys get renamed, defaults move, values
//  change meaning. Each change is one numbered step here. The app runs every
//  step it hasn't seen at launch, and a backup file carries the version it
//  was written at, so a file saved by an older build is brought up to date
//  as it is imported instead of silently setting keys nothing reads.
//
//  Adding a migration: append a Step with the next number and bump nothing
//  else — `currentVersion` is derived from the list.
//

import Foundation

enum SettingsMigration {
    /// Where the schema version lives, both in the app's defaults and in a backup file.
    static let versionKey = "settingsSchemaVersion"

    /// A change that needs to touch stored values.
    struct Step {
        let version: Int
        let name: String
        /// Rewrites a flat settings dictionary in place. Must be safe to run twice.
        let apply: (inout [String: Any]) -> Void
    }

    /// Old key → new key, for the HUD → OSD rename. A saved false has to survive, so
    /// the move only happens when the new key is absent.
    static let renamedKeys: [(old: String, new: String)] = [
        ("hudReplacement", "osdReplacement"),
        ("inlineHUD", "inlineOSD"),
        ("showOpenNotchHUD", "showOpenNotchOSD"),
        ("showOpenNotchHUDPercentage", "showOpenNotchOSDPercentage"),
        ("showClosedNotchHUDPercentage", "showClosedNotchOSDPercentage"),
    ]

    static let steps: [Step] = [
        Step(version: 1, name: "HUD settings renamed to OSD") { settings in
            for (old, new) in renamedKeys where settings[new] == nil {
                if let value = settings[old] { settings[new] = value }
            }
        },
    ]

    static var currentVersion: Int { steps.map(\.version).max() ?? 0 }

    /// Brings a settings dictionary written at `version` up to date. Unknown keys pass through.
    static func upgrade(_ settings: [String: Any], from version: Int) -> [String: Any] {
        var result = settings
        for step in steps.sorted(by: { $0.version < $1.version }) where step.version > version {
            step.apply(&result)
        }
        return result
    }

    /// Runs every step the stored defaults haven't seen. Returns how many ran.
    @discardableResult
    static func migrate(_ defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "") -> Int {
        let stored = defaults.integer(forKey: versionKey)
        guard stored < currentVersion else { return 0 }
        let before = defaults.persistentDomain(forName: domain) ?? [:]
        let after = upgrade(before, from: stored)
        // Only write what a step actually added or changed.
        for (key, value) in after where !(before[key].map { NSObject.isEqual($0, to: value) } ?? false) {
            defaults.set(value, forKey: key)
        }
        defaults.set(currentVersion, forKey: versionKey)
        return steps.filter { $0.version > stored }.count
    }
}

private extension NSObject {
    static func isEqual(_ a: Any, to b: Any) -> Bool {
        (a as? NSObject)?.isEqual(b) ?? false
    }
}
