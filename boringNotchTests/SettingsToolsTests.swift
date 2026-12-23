//
//  SettingsToolsTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class SettingsToolsTests: XCTestCase {
    func testDataAndSystemKeysAreNotSettings() {
        XCTAssertFalse(SettingsTools.isSetting("deviceVolumes"))
        XCTAssertFalse(SettingsTools.isSetting("deviceDrainRates"))
        XCTAssertFalse(SettingsTools.isSetting("featureTourSeen"))
        XCTAssertFalse(SettingsTools.isSetting("NSWindow Frame Settings"))
        XCTAssertFalse(SettingsTools.isSetting("SULastCheckTime"))
        XCTAssertTrue(SettingsTools.isSetting("notchVisualizerStyle"))
    }

    func testLongestPrefixOwnsTheKey() {
        XCTAssertEqual(SettingsTools.owner(of: "notchVisualizerEdgeGlow"), "glow")
        XCTAssertEqual(SettingsTools.owner(of: "notchVisualizerLyricStyle"), "lyrics")
        XCTAssertEqual(SettingsTools.owner(of: "notchVisualizerStyle"), "visualizer")
        XCTAssertEqual(SettingsTools.owner(of: "clipboardMaxEntries"), "clipboard")
        XCTAssertNil(SettingsTools.owner(of: "somethingElse"))
    }

    func testExportImportRoundTripSkipsData() throws {
        let data = try SettingsTools.exportData(settings: ["notchVisualizerStyle": "wave", "mirror": true, "deviceVolumes": ["x": 0.5]].filter { SettingsTools.isSetting($0.key) })
        let suite = UserDefaults(suiteName: "SettingsToolsTests-\(UUID().uuidString)")!
        let count = try SettingsTools.importData(data, into: suite)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(suite.string(forKey: "notchVisualizerStyle"), "wave")
        XCTAssertNil(suite.object(forKey: "deviceVolumes"))
        XCTAssertThrowsError(try SettingsTools.importData(Data("nope".utf8), into: suite))
    }

    func testResetRemovesOnlyThatFeaturesKeys() {
        let name = "SettingsToolsTests-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        suite.set("wave", forKey: "notchVisualizerStyle")
        suite.set(true, forKey: "notchVisualizerEdgeGlow")
        suite.set(0.5, forKey: "deviceVolumes")
        let count = SettingsTools.reset(feature: "visualizer", defaults: suite, keys: ["notchVisualizerStyle", "notchVisualizerEdgeGlow", "deviceVolumes"])
        XCTAssertEqual(count, 1)
        // Read what is actually stored in the suite: object(forKey:) would also answer with defaults
        // that other tests registered for the whole process, which made this test order-dependent.
        let stored = suite.persistentDomain(forName: name) ?? [:]
        XCTAssertNil(stored["notchVisualizerStyle"])
        XCTAssertNotNil(stored["notchVisualizerEdgeGlow"], "the glow is its own feature")
        XCTAssertNotNil(stored["deviceVolumes"])
    }
}
