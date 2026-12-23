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

// MARK: Phase 2 — layout, pins, search

final class LayoutAndSearchTests: XCTestCase {
    func testStoredListsAreRepairedAndStayOrdered() {
        XCTAssertEqual(HomeLayout.normalized([HomeModule.mirror, .mirror]), [.mirror, .music, .calendar])
        XCTAssertEqual(HomeLayout.normalized([HomeModule]()), HomeModule.allCases)
    }

    func testModulesObeyTheirSwitchesButMusicStays() {
        let order: [HomeModule] = [.calendar, .music, .mirror]
        XCTAssertEqual(HomeLayout.visibleModules(order: order, calendar: true, mirror: false), [.calendar, .music])
        XCTAssertEqual(HomeLayout.visibleModules(order: order, calendar: false, mirror: false), [.music])
    }

    func testTabsAreLimitedToWhatIsAvailableAndHomeNeverDisappears() {
        let order: [NotchTab] = [.tasks, .shelf, .home, .search]
        XCTAssertEqual(HomeLayout.visibleTabs(order: order, available: [.tasks]), [.tasks, .home])
        XCTAssertEqual(HomeLayout.visibleTabs(order: order, available: []), [.home])
        XCTAssertEqual(HomeLayout.landingTab(preferred: .shelf, visible: [.home, .tasks]), .home)
        XCTAssertEqual(HomeLayout.landingTab(preferred: .tasks, visible: [.home, .tasks]), .tasks)
    }

    func testMovingStopsAtTheEnds() {
        XCTAssertEqual(HomeLayout.moved([1, 2, 3], 1, by: -1), [1, 2, 3])
        XCTAssertEqual(HomeLayout.moved([1, 2, 3], 2, by: 1), [1, 3, 2])
    }

    func testPinningTwiceUnpinsAndTheListIsCapped() {
        let a = PinStore.link(URL(string: "https://example.com")!)
        let once = PinStore.toggled(a, in: [])
        XCTAssertEqual(once.count, 1)
        XCTAssertTrue(PinStore.toggled(a, in: once).isEmpty)
        let many = (0..<80).reduce([PinnedItem]()) { PinStore.toggled(PinStore.text("note \($1)"), in: $0) }
        XCTAssertEqual(many.count, PinStore.limit)
        XCTAssertEqual(many.first?.payload, "note 79")
    }

    func testPinsForFilesThatAreGoneArePruned() {
        let gone = PinStore.file(URL(fileURLWithPath: "/definitely/not/here.txt"))
        let text = PinStore.text("keep")
        XCTAssertEqual(PinStore.pruned([gone, text], fileExists: { _ in false }), [text])
    }

    func testQueryPrefixes() {
        XCTAssertEqual(SearchQuery.parse("@clip invoice"), SearchQuery(text: "invoice", source: .clipboard))
        XCTAssertEqual(SearchQuery.parse("#"), SearchQuery(text: "", pinnedOnly: true))
        XCTAssertTrue(SearchQuery.parse("> clear").isCommand)
        XCTAssertEqual(SearchQuery.parse("> clear").text, "clear")
        XCTAssertEqual(SearchQuery.parse("@nonsense hello").text, "@nonsense hello", "an unknown handle is just text")
        XCTAssertTrue(SearchQuery.parse("   ").isEmpty)
    }

    func testResultsFilterBySourceAndPutPinsFirst() {
        func hit(_ id: String, _ source: SearchSource, _ title: String, pinned: Bool = false) -> SearchHit {
            SearchHit(id: id, source: source, title: title, symbol: "x", pinned: pinned, action: .copy(title))
        }
        let hits = [hit("1", .clipboard, "invoice march"), hit("2", .pins, "invoice pinned", pinned: true), hit("3", .shelf, "invoice.pdf")]
        let all = UniversalSearch.results(for: SearchQuery.parse("invoice"), in: hits)
        XCTAssertEqual(all.first?.id, "2")
        XCTAssertEqual(UniversalSearch.results(for: SearchQuery.parse("@shelf invoice"), in: hits).map(\.id), ["3"])
        XCTAssertEqual(UniversalSearch.results(for: SearchQuery.parse("#"), in: hits).map(\.id), ["2"])
        XCTAssertTrue(UniversalSearch.results(for: SearchQuery.parse("zzz"), in: hits).isEmpty)
    }

    func testEachSourceIsLimited() {
        let hits = (0..<20).map { SearchHit(id: "\($0)", source: .clipboard, title: "note \($0)", symbol: "x", action: .copy("")) }
        XCTAssertEqual(UniversalSearch.results(for: SearchQuery.parse("note"), in: hits).count, UniversalSearch.perSourceLimit)
    }

    func testLyricLineMatching() {
        let lyrics = "First line\nThe quick brown fox\nLast one"
        XCTAssertEqual(UniversalSearch.matchingLine(in: lyrics, query: "BROWN"), "The quick brown fox")
        XCTAssertNil(UniversalSearch.matchingLine(in: lyrics, query: "b"), "one letter is too short to search")
    }

    func testCommandsAreSearchableAndOnlyClearingIsDestructive() {
        XCTAssertEqual(SearchCommand.matching("settings").first?.kind, .openSettings)
        XCTAssertEqual(SearchCommand.all.filter(\.destructive).map(\.kind), [.clearClipboard])
        XCTAssertEqual(SearchCommand.matching("").count, SearchCommand.all.count)
    }
}

// MARK: Phase 3 — feedback and motion

final class FeedbackAndMotionTests: XCTestCase {
    func testOffMeansNoHapticAndSoundsFollowTheirSwitch() {
        let quiet = NotchFeedback.plan(for: .drop, hapticsOn: false, strength: .firm, soundsOn: false, pack: .soft, volume: 0.5)
        XCTAssertNil(quiet.haptic)
        XCTAssertNil(quiet.sound)
        let loud = NotchFeedback.plan(for: .drop, hapticsOn: true, strength: .firm, soundsOn: true, pack: .soft, volume: 0.5)
        XCTAssertEqual(loud.haptic, .levelChange)
        XCTAssertEqual(loud.sound, "Tink")
        XCTAssertNil(NotchFeedback.plan(for: .drop, hapticsOn: true, strength: .off, soundsOn: true, pack: .soft, volume: 1).haptic)
        XCTAssertNil(NotchFeedback.plan(for: .drop, hapticsOn: true, strength: .subtle, soundsOn: true, pack: .soft, volume: 1, eventSoundOn: false).sound)
    }

    func testVolumeIsClampedAndEveryPackKnowsEveryEvent() {
        XCTAssertEqual(NotchFeedback.plan(for: .copy, hapticsOn: false, strength: .off, soundsOn: true, pack: .glass, volume: 7).volume, 1)
        XCTAssertEqual(NotchFeedback.plan(for: .copy, hapticsOn: false, strength: .off, soundsOn: true, pack: .glass, volume: -1).volume, 0)
        for pack in SoundPack.allCases {
            XCTAssertTrue(FeedbackEvent.allCases.contains { pack.sound(for: $0) != nil }, "\(pack) has at least one sound")
        }
    }

    func testTheSameEventIsNotRepeatedInsideTheGap() {
        let now = Date()
        XCTAssertTrue(NotchFeedback.shouldFire(.drop, now: now, last: [:]))
        XCTAssertFalse(NotchFeedback.shouldFire(.drop, now: now.addingTimeInterval(0.05), last: [.drop: now]))
        XCTAssertTrue(NotchFeedback.shouldFire(.drop, now: now.addingTimeInterval(0.5), last: [.drop: now]))
        XCTAssertTrue(NotchFeedback.shouldFire(.copy, now: now.addingTimeInterval(0.05), last: [.drop: now]), "other events are independent")
    }

    func testFluidIsBouncierAndSpeedScalesBothStyles() {
        let standard = NotchMotion.spring(opening: true, style: .standard, speed: 1)
        let fluid = NotchMotion.spring(opening: true, style: .fluid, speed: 1)
        XCTAssertLessThan(fluid.damping, standard.damping)
        let faster = NotchMotion.spring(opening: true, style: .standard, speed: 2)
        XCTAssertEqual(faster.response, standard.response / 2, accuracy: 0.0001)
        XCTAssertEqual(standard, Spring(response: 0.42, damping: 0.8), "standard keeps the original numbers")
        XCTAssertEqual(NotchMotion.hoverScale(style: .fluid, reduceMotion: true), 1)
    }

    private typealias Spring = NotchMotion.Spring
}
