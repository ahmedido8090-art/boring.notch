//
//  FoundationTests.swift
//  boringNotchTests
//
//  Settings migration, feature flags, activity priority and accessibility overrides.
//

import XCTest

@testable import boringNotch

final class FoundationTests: XCTestCase {
    // MARK: Migration

    func testOldKeysMoveButNeverOverwriteANewValue() {
        let old: [String: Any] = ["hudReplacement": true, "inlineHUD": true, "inlineOSD": false]
        let result = SettingsMigration.upgrade(old, from: 0)
        XCTAssertEqual(result["osdReplacement"] as? Bool, true)
        XCTAssertEqual(result["inlineOSD"] as? Bool, false, "a saved false must survive")
    }

    func testStepsAlreadySeenAreSkippedAndRunningTwiceIsSafe() {
        let old: [String: Any] = ["hudReplacement": true]
        let current = SettingsMigration.upgrade(old, from: SettingsMigration.currentVersion)
        XCTAssertNil(current["osdReplacement"])
        let once = SettingsMigration.upgrade(old, from: 0)
        let twice = SettingsMigration.upgrade(once, from: 0)
        XCTAssertEqual(once["osdReplacement"] as? Bool, twice["osdReplacement"] as? Bool)
    }

    func testMigrateStampsTheVersionOnce() {
        let name = "FoundationTests-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        suite.set(true, forKey: "hudReplacement")
        XCTAssertEqual(SettingsMigration.migrate(suite, domain: name), SettingsMigration.steps.count)
        XCTAssertEqual(suite.bool(forKey: "osdReplacement"), true)
        XCTAssertEqual(suite.integer(forKey: SettingsMigration.versionKey), SettingsMigration.currentVersion)
        XCTAssertEqual(SettingsMigration.migrate(suite, domain: name), 0)
    }

    func testBackupCarriesItsVersionAndUnversionedBackupsAreUpgraded() throws {
        let data = try SettingsTools.exportData(settings: ["mirror": true])
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        XCTAssertEqual(plist?[SettingsMigration.versionKey] as? Int, SettingsMigration.currentVersion)

        let legacy = try PropertyListSerialization.data(fromPropertyList: ["hudReplacement": true], format: .xml, options: 0)
        let suite = UserDefaults(suiteName: "FoundationTests-\(UUID().uuidString)")!
        try SettingsTools.importData(legacy, into: suite)
        XCTAssertEqual(suite.bool(forKey: "osdReplacement"), true)
        XCTAssertNil(suite.object(forKey: SettingsMigration.versionKey), "the version is data, not a setting")
    }

    // MARK: Feature flags

    func testFlagsFallBackToTheRecommendationAndOnlyStoreDifferences() {
        let flag = FeatureFlag.soundEffects
        XCTAssertFalse(flag.recommended)
        XCTAssertFalse(flag.isEnabled(overrides: [:]))
        let on = FeatureFlag.set(flag, enabled: true, in: [:])
        XCTAssertEqual(on, [flag.rawValue: true])
        XCTAssertTrue(flag.isEnabled(overrides: on))
        XCTAssertEqual(FeatureFlag.set(flag, enabled: false, in: on), [:], "matching the recommendation clears the override")
    }

    func testEveryFlagHasTextAndASymbol() {
        for flag in FeatureFlag.allCases {
            XCTAssertFalse(flag.title.isEmpty)
            XCTAssertFalse(flag.summary.isEmpty)
            XCTAssertFalse(flag.symbol.isEmpty)
        }
    }

    // MARK: Activity priority

    func testPriorityOrdersByKindAndKeepsArrivalOrderWithinAKind() {
        let items = [("m", ActivityKind.music), ("d1", .download), ("n", .notification), ("d2", .download)]
        let byDefault = ActivityPriority.sorted(items, order: ActivityKind.defaultOrder) { $0.1 }.map(\.0)
        XCTAssertEqual(byDefault, ["n", "d1", "d2", "m"])
        let musicFirst = ActivityPriority.sorted(items, order: [.music, .download, .notification]) { $0.1 }.map(\.0)
        XCTAssertEqual(musicFirst, ["m", "d1", "d2", "n"])
    }

    func testStoredOrderIsRepaired() {
        XCTAssertEqual(ActivityPriority.normalized([.music, .music]), [.music, .notification, .download])
        XCTAssertEqual(ActivityPriority.normalized([]), ActivityKind.defaultOrder)
    }

    // MARK: Accessibility

    func testOverridesBeatTheSystemSetting() {
        XCTAssertTrue(AccessibilityOverride.system.resolve(system: true))
        XCTAssertFalse(AccessibilityOverride.system.resolve(system: false))
        XCTAssertTrue(AccessibilityOverride.on.resolve(system: false))
        XCTAssertFalse(AccessibilityOverride.off.resolve(system: true))
    }
}
