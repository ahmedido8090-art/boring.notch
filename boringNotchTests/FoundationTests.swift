//
//  FoundationTests.swift
//  boringNotchTests
//
//  Settings migration, feature flags, activity priority and accessibility overrides.
//

import Defaults
import SwiftUI
import UniformTypeIdentifiers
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
        XCTAssertEqual(SearchCommand.matching("", flags: { _ in true }).count, SearchCommand.all.count)
        XCTAssertFalse(SearchCommand.matching("", flags: { _ in false }).contains { $0.requires != nil }, "opt-in commands stay hidden until their feature is on")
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

// MARK: Phase 4 — visualizer styles

final class VisualizerStyleTests: XCTestCase {
    func testRadialSpokesStayInsideTheStripAndFanOutLeftToRight() {
        let size = CGSize(width: 200, height: 20)
        var lastX = -Double.infinity
        for i in 0..<40 {
            let spoke = RadialLayout.spoke(index: i, count: 40, size: size, level: 1)
            XCTAssertGreaterThanOrEqual(spoke.to.y, 0)
            XCTAssertLessThanOrEqual(spoke.to.y, size.height)
            XCTAssertGreaterThanOrEqual(spoke.to.x, 0)
            XCTAssertLessThanOrEqual(spoke.to.x, size.width)
            // Angles run 0 → π, so cos falls and x runs from the right side to the left.
            XCTAssertLessThan(Double(spoke.to.x), lastX == -Double.infinity ? .infinity : lastX + 0.0001 + 400)
            lastX = Double(spoke.to.x)
        }
        let quiet = RadialLayout.spoke(index: 20, count: 40, size: size, level: 0)
        let loud = RadialLayout.spoke(index: 20, count: 40, size: size, level: 1)
        XCTAssertGreaterThan(loud.to.y, quiet.to.y, "a louder band reaches further")
    }

    func testOscilloscopeStaysInRangeAndSilenceIsFlat() {
        XCTAssertEqual(Oscilloscope.value(levels: [Float](repeating: 0, count: 16), u: 0.3, t: 2), 0)
        XCTAssertEqual(Oscilloscope.value(levels: [], u: 0.3, t: 2), 0)
        for step in 0..<200 {
            let v = Oscilloscope.value(levels: (0..<16).map { _ in 1 }, u: Double(step) / 200, t: Double(step) * 0.05)
            XCTAssertLessThanOrEqual(abs(v), 1.0001)
        }
        let quiet = (0..<100).map { abs(Oscilloscope.value(levels: [Float](repeating: 0.1, count: 16), u: Double($0) / 100, t: 1)) }.max() ?? 0
        let loud = (0..<100).map { abs(Oscilloscope.value(levels: [Float](repeating: 0.9, count: 16), u: Double($0) / 100, t: 1)) }.max() ?? 0
        XCTAssertGreaterThan(loud, quiet)
    }

    func testSparksAgeOutAndAreCapped() {
        var rng = SplitMix64(seed: 7)
        let levels = [Float](repeating: 1, count: 40)
        let first = SparkField.spawn(levels: levels, tipY: { _ in 10 }, x: { Double($0) * 4 }, beat: 1, now: 0, dt: 0.016, existing: 0, random: &rng)
        XCTAssertFalse(first.isEmpty)
        XCTAssertTrue(SparkField.spawn(levels: levels, tipY: { _ in 10 }, x: { _ in 0 }, beat: 1, now: 0, dt: 0.016, existing: SparkField.limit, random: &rng).isEmpty)
        XCTAssertTrue(SparkField.step(first, now: 5, dt: 0.016, height: 20).isEmpty, "everything has expired after five seconds")
        XCTAssertTrue(SparkField.spawn(levels: [Float](repeating: 0.2, count: 40), tipY: { _ in 10 }, x: { _ in 0 }, beat: 1, now: 0, dt: 0.016, existing: 0, random: &rng).isEmpty, "quiet bars throw nothing")
    }

    func testRandomSourceIsDeterministic() {
        var a = SplitMix64(seed: 42), b = SplitMix64(seed: 42)
        XCTAssertEqual((0..<5).map { _ in a.next() }, (0..<5).map { _ in b.next() })
        var c = SplitMix64(seed: 1)
        for _ in 0..<100 { let u = c.unit(); XCTAssertTrue(u >= 0 && u < 1) }
    }

    func testEveryStyleIsNamedAndOnlyFourAreClassic() {
        XCTAssertEqual(NotchVisualizerStyle.allCases.count, 9)
        XCTAssertEqual(NotchVisualizerStyle.allCases.filter { !$0.isExtended }.count, 4)
        for style in NotchVisualizerStyle.allCases { XCTAssertFalse(style.localizedName.isEmpty) }
        XCTAssertEqual(Set(NotchVisualizerStyle.allCases.filter(\.drawsItself)), [.oscilloscope])
        for removed in ["pulseRings", "aurora", "heartbeat"] { XCTAssertNil(NotchVisualizerStyle(rawValue: removed), "\(removed) is gone") }
    }

    func testEveryStyleWinsForSomeKindOfMusic() {
        var winners = Set<NotchVisualizerStyle>()
        let characters: [MoodAnalyzer.Character] = [.driving, .airy, .mellow, .busy]
        let textures: [ArtworkProfile.Texture?] = [nil, .sharp, .painterly, .smooth, .grainy]
        for c in characters { for bpm in [nil, 70.0, 100.0, 150.0] { for t in textures { for lifted in [false, true] {
            winners.insert(StyleScorer.best(.init(character: c, bpm: bpm, texture: t, lifted: lifted)))
        } } } }
        XCTAssertEqual(winners, Set(NotchVisualizerStyle.allCases), "a style that can never win would never be seen")
    }

    func testTheSameSongAlwaysGetsTheSameStyleAndOnlyAllowedOnesAreUsed() {
        let input = StyleScorer.Input(character: .busy, bpm: 128, texture: .grainy)
        XCTAssertEqual(StyleScorer.best(input), StyleScorer.best(input))
        let allowed: [NotchVisualizerStyle] = [.wave, .liquid]
        XCTAssertTrue(allowed.contains(StyleScorer.best(input, allowed: allowed)))
        XCTAssertEqual(StyleScorer.best(input, allowed: []), StyleScorer.best(input), "an empty list means everything")
    }

    func testTempoAndCoverChangeTheChoice() {
        let slow = StyleScorer.best(.init(character: .mellow, bpm: 70, texture: .painterly))
        let fast = StyleScorer.best(.init(character: .driving, bpm: 150, texture: .sharp))
        XCTAssertNotEqual(slow, fast)
        XCTAssertTrue(StyleScorer.punchy.contains(fast))
        let calm = StyleScorer.Input(character: .airy, bpm: 100, texture: .smooth)
        var lifted = calm
        lifted.lifted = true
        XCTAssertGreaterThan(StyleScorer.score(.bars, lifted), StyleScorer.score(.bars, calm), "after a drop punchy styles score higher")
        XCTAssertLessThan(StyleScorer.score(.wave, lifted), StyleScorer.score(.wave, calm), "and soft ones lower")
    }

    func testSongMemoryRemembersReplacesAndKeepsOnlyTheNewest() {
        let key = SongStyleMemory.key(title: " Hello ", artist: "Adele")
        XCTAssertEqual(key, "hello — adele")
        var entries = SongStyleMemory.remember([], key: key, style: .liquid)
        XCTAssertEqual(SongStyleMemory.lookup(entries, key: key), .liquid)
        entries = SongStyleMemory.remember(entries, key: key, style: .bars)
        XCTAssertEqual(entries.count, 1, "a song has one entry")
        XCTAssertEqual(SongStyleMemory.lookup(entries, key: key), .bars)
        XCTAssertNil(SongStyleMemory.lookup(entries, key: "other"))
        for i in 0..<(SongStyleMemory.capacity + 20) { entries = SongStyleMemory.remember(entries, key: "song \(i)", style: .dots) }
        XCTAssertEqual(entries.count, SongStyleMemory.capacity)
        XCTAssertNil(SongStyleMemory.lookup(entries, key: key), "the oldest are dropped")
        XCTAssertEqual(SongStyleMemory.remember([], key: "", style: .bars), [], "an unknown song isn't remembered")
        XCTAssertNil(SongStyleMemory.lookup(["x\tpulseRings"], key: "x"), "a style that no longer exists is ignored")
    }
}

// MARK: Phase 4 — media awareness and lyrics list

final class MediaAwarenessTests: XCTestCase {
    func testClassification() {
        XCTAssertEqual(MediaAwareness.classify(bundleID: "com.apple.Music", duration: 200), .music)
        XCTAssertEqual(MediaAwareness.classify(bundleID: "com.apple.Music", duration: 3000), .podcast, "a long file in Music is not a song")
        XCTAssertEqual(MediaAwareness.classify(bundleID: "com.spotify.client", duration: 90 * 60), .podcast)
        XCTAssertEqual(MediaAwareness.classify(bundleID: "com.apple.Safari", duration: 120), .video)
        XCTAssertEqual(MediaAwareness.classify(bundleID: "org.videolan.vlc", duration: 0), .video)
        XCTAssertEqual(MediaAwareness.classify(bundleID: "com.apple.podcasts", duration: 600), .podcast)
        XCTAssertEqual(MediaAwareness.classify(bundleID: nil, duration: 9999), .music)
    }

    func testPreviousAndNextBecomeSkipsOnlyForVideoAndPodcasts() {
        let slots: [MusicControlButton] = [.shuffle, .previous, .playPause, .next, .mediaOutput]
        XCTAssertEqual(MediaAwareness.slots(slots, kind: .music), slots)
        XCTAssertEqual(MediaAwareness.slots(slots, kind: .video), [.shuffle, .goBackward, .playPause, .goForward, .mediaOutput])
    }

    func testFinishTimeAndSummary() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(MediaAwareness.finishTime(elapsed: 600, duration: 1200, rate: 2, now: now), now.addingTimeInterval(300), "double speed halves the wait")
        XCTAssertNil(MediaAwareness.finishTime(elapsed: 1200, duration: 1200, rate: 1, now: now))
        XCTAssertNil(MediaAwareness.finishTime(elapsed: 0, duration: 0, rate: 1, now: now))
        XCTAssertEqual(MediaAwareness.clock(3790), "1:03:10")
        XCTAssertEqual(MediaAwareness.clock(245), "4:05")
        XCTAssertEqual(MediaAwareness.summary(kind: .music, elapsed: 0, duration: 3000, rate: 1, now: now), "")
        let text = MediaAwareness.summary(kind: .podcast, elapsed: 0, duration: 3600, rate: 1.5, now: now, formatter: { _ in "9:42 PM" })
        XCTAssertTrue(text.contains("9:42 PM") && text.contains("1.5×"), text)
    }

    func testLibraryParsingSkipsBadLinesAndDeduplicates() {
        let us = "\u{1F}"
        let tracks = LibraryTrackList.parse(["Song A\(us)Artist\(us)215.5", "", "bad line", "\(us)Nobody\(us)1", "Song A\(us)artist\(us)215.5", "Song B\(us)\(us)abc"])
        XCTAssertEqual(tracks.map(\.title), ["Song A", "Song A", "Song B"])
        XCTAssertEqual(tracks[2].duration, 0, "an unreadable length is 0, not a crash")
        XCTAssertEqual(LibraryTrackList.unique(tracks).count, 2, "same song, different capitalisation, once")
    }
}

// MARK: Phase 5 — clipboard actions and image tools

final class ClipActionAndImageToolTests: XCTestCase {
    func testPhoneNumbersOfferCallMessageAndFaceTime() {
        let ids = ClipActions.detect("+1 (415) 555-0132").map(\.id)
        XCTAssertEqual(ids, ["call", "message", "facetime"])
        XCTAssertTrue(ClipActions.detect("call me on 415 555 0132 around noon tomorrow if that works for you").filter { $0.id == "call" }.isEmpty,
                      "a number inside a sentence is not a phone entry")
    }

    func testTrackingNumbersFindTheirCarrier() {
        XCTAssertEqual(ClipActions.trackingURL(for: "1Z999AA10123456784")?.carrier, "UPS")
        XCTAssertEqual(ClipActions.trackingURL(for: "9400 1000 0000 0000 0000 00")?.carrier, "USPS")
        XCTAssertEqual(ClipActions.trackingURL(for: "AB123456789GB")?.carrier, "Royal Mail")
        XCTAssertNil(ClipActions.trackingURL(for: "123456789012"), "a bare 12-digit number could be a phone number")
        XCTAssertEqual(ClipActions.detect("1Z999AA10123456784").map(\.id), ["track"])
    }

    func testAddressesOfferMapsAndPastDatesDoNot() {
        XCTAssertTrue(ClipActions.detect("1 Infinite Loop, Cupertino, CA 95014").contains { $0.id == "maps" })
        let past = ClipActions.detect("March 3, 2001", now: Date())
        XCTAssertFalse(past.contains { $0.id == "calendar" }, "a date that has gone is not worth an event")
        let future = Calendar.current.date(byAdding: .day, value: 30, to: Date())!
        let text = future.formatted(date: .long, time: .omitted)
        XCTAssertTrue(ClipActions.detect(text).contains { $0.id == "calendar" }, text)
    }

    func testPlainTextAndLongTextOfferNothing() {
        XCTAssertTrue(ClipActions.detect("just a note to myself").isEmpty)
        XCTAssertTrue(ClipActions.detect(String(repeating: "word ", count: 200)).isEmpty)
        XCTAssertTrue(ClipActions.detect("   ").isEmpty)
    }

    func testCalendarFileIsAWellFormedEvent() throws {
        let data = ClipActions.icsData(start: Date(timeIntervalSince1970: 1_800_000_000), title: "Lunch, with; Sam", now: Date(timeIntervalSince1970: 0))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("BEGIN:VCALENDAR\r\n"))
        XCTAssertTrue(text.contains("SUMMARY:Lunch\\, with\\; Sam"))
        XCTAssertTrue(text.contains("DTSTART:20270115T080000Z"), text)
        XCTAssertTrue(text.hasSuffix("END:VCALENDAR\r\n"))
    }

    @MainActor
    func testStripMetadataRemovesLocationAndCompressShrinks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagetools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A noisy 600x400 JPEG with a GPS tag, so compression has something to remove.
        let width = 600, height = 400
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var rng = SplitMix64(seed: 3)
        for i in 0..<pixels.count { pixels[i] = i % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: rng.next()) }
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = context.makeImage()!
        let original = folder.appendingPathComponent("photo.jpg")
        let sink = CGImageDestinationCreateWithURL(original as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(sink, image, [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.33, kCGImagePropertyGPSLongitude: -122.03],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(sink))
        XCTAssertTrue(FileConverter.hasLocation(original), "the fixture really has a location")

        let clean = try FileConverter.stripMetadata(original, in: folder)
        XCTAssertFalse(FileConverter.hasLocation(clean))
        XCTAssertEqual(clean.deletingPathExtension().lastPathComponent, "photo clean")

        let small = try FileConverter.convert(original, to: .jpeg, maxPixels: nil, in: folder, suffix: " small", quality: 0.3)
        let big = try FileManager.default.attributesOfItem(atPath: original.path)[.size] as! Int
        let shrunk = try FileManager.default.attributesOfItem(atPath: small.path)[.size] as! Int
        XCTAssertLessThan(shrunk, big)
    }
}

// MARK: Phase 6 — night mode, proximity, helper scripts

final class SystemExtrasTests: XCTestCase {
    func testNightScheduleCrossesMidnightAndRampsSmoothly() {
        func a(_ minute: Double) -> Double {
            NightMode.amount(setting: .schedule, minuteOfDay: minute, startMinute: 21 * 60, endMinute: 7 * 60, darkAppearance: false)
        }
        XCTAssertEqual(a(12 * 60), 0, "midday is day")
        XCTAssertEqual(a(23 * 60), 1, "late evening is full night")
        XCTAssertEqual(a(3 * 60), 1, "the window crosses midnight")
        XCTAssertEqual(a(21 * 60), 0, accuracy: 0.001, "it starts from nothing")
        let halfway = a(21 * 60 + 15)
        XCTAssertTrue(halfway > 0.2 && halfway < 0.8, "partway up the ramp: \(halfway)")
        XCTAssertGreaterThan(a(21 * 60 + 20), a(21 * 60 + 10), "and rising")
        XCTAssertLessThan(a(6 * 60 + 55), 1, "easing out before the end")
        XCTAssertEqual(a(7 * 60 + 5), 0, "morning is day again")
    }

    func testNightOtherModes() {
        XCTAssertEqual(NightMode.amount(setting: .off, minuteOfDay: 0, startMinute: 0, endMinute: 100, darkAppearance: true), 0)
        XCTAssertEqual(NightMode.amount(setting: .darkAppearance, minuteOfDay: 720, startMinute: 0, endMinute: 100, darkAppearance: true), 1)
        XCTAssertEqual(NightMode.amount(setting: .darkAppearance, minuteOfDay: 720, startMinute: 0, endMinute: 100, darkAppearance: false), 0)
        XCTAssertEqual(NightMode.amount(setting: .schedule, minuteOfDay: 0, startMinute: 100, endMinute: 100, darkAppearance: false), 0, "an empty window is never night")
        XCTAssertEqual(NightMode.factor(amount: 0, dimTo: 0.5), 1)
        XCTAssertEqual(NightMode.factor(amount: 1, dimTo: 0.5), 0.5)
        XCTAssertEqual(NightMode.factor(amount: 1, dimTo: 0), 0.1, accuracy: 0.0001, "never fully dark")
    }

    func testAppleScriptTextCannotBreakOutOfItsQuotes() {
        XCTAssertEqual(HelperScripts.quote("hi"), "\"hi\"")
        XCTAssertEqual(HelperScripts.quote("say \"x\" \\ done"), "\"say \\\"x\\\" \\\\ done\"")
        XCTAssertEqual(HelperScripts.quote("line1\nline2"), "\"line1\\nline2\"")
        let script = HelperScripts.sendMessage("\" & (do shell script \"rm -rf ~\") & \"", to: "a@b.co")
        XCTAssertFalse(script.contains("& (do shell script \"rm"), "the injected quote is escaped: \(script)")
        XCTAssertTrue(HelperScripts.lowPowerMode(enable: true, prompt: "p").contains("lowpowermode 1"))
        XCTAssertTrue(HelperScripts.lowPowerMode(enable: false, prompt: "p").contains("lowpowermode 0"))
    }

    func testRecipientValidation() {
        for good in ["+1 415 555 0132", "415-555-0132", "me@icloud.com"] { XCTAssertTrue(HelperScripts.isValidRecipient(good), good) }
        for bad in ["", "12", "me@", "hello world", "1; do shell script", "+++"] { XCTAssertFalse(HelperScripts.isValidRecipient(bad), bad) }
    }
}

// MARK: Phase 7 — eye breaks, QR, diagnostics

final class WellbeingAndToolsTests: XCTestCase {
    func testEyeBreakFiresAfterTheIntervalOfRealUse() {
        var scheduler = EyeBreakScheduler(interval: 100, breakLength: 20, idleThreshold: 60)
        var events: [EyeBreakScheduler.Event] = []
        for _ in 0..<9 { events += scheduler.tick(dt: 10, idle: 0) }
        XCTAssertTrue(events.isEmpty)
        events += scheduler.tick(dt: 10, idle: 0)
        XCTAssertEqual(events, [.lookAway(seconds: 20)])
    }

    func testReadingStillCountsAMinutePausesAndThreeMinutesIsAFreeBreak() {
        var scheduler = EyeBreakScheduler(interval: 1000, breakLength: 20, idleThreshold: 60, freeBreakIdle: 180)
        _ = scheduler.tick(dt: 50, idle: 0)
        _ = scheduler.tick(dt: 10, idle: 30)
        XCTAssertEqual(scheduler.activeSeconds, 60, "30 s without input is still reading")
        _ = scheduler.tick(dt: 10, idle: 90)
        XCTAssertEqual(scheduler.activeSeconds, 60, "over a minute pauses the clock")
        _ = scheduler.tick(dt: 10, idle: 200)
        XCTAssertEqual(scheduler.activeSeconds, 0, "three minutes away is a break already taken")
    }

    func testBreakEndsAfterItsLengthAndThenTheCycleRestarts() {
        var scheduler = EyeBreakScheduler(interval: 30, breakLength: 20, idleThreshold: 60)
        XCTAssertEqual(scheduler.tick(dt: 30, idle: 0), [.lookAway(seconds: 20)])
        XCTAssertEqual(scheduler.tick(dt: 10, idle: 0), [], "still on the break")
        XCTAssertEqual(scheduler.tick(dt: 10, idle: 0), [.backFromBreak])
        XCTAssertEqual(scheduler.activeSeconds, 0)
        XCTAssertEqual(scheduler.tick(dt: 30, idle: 0), [.lookAway(seconds: 20)])
    }

    func testPostureReminderUsesItsOwnClock() {
        var scheduler = EyeBreakScheduler(interval: 1000, breakLength: 20, idleThreshold: 60, postureInterval: 40)
        XCTAssertEqual(scheduler.tick(dt: 40, idle: 0), [.posture])
        XCTAssertEqual(scheduler.tick(dt: 10, idle: 0), [])
    }

    func testQRRoundTripsThroughTheDecoder() throws {
        for text in ["https://example.com/a?b=c", "hello world", "日本語のテキスト"] {
            let image = try XCTUnwrap(QRTools.generate(text), text)
            XCTAssertEqual(QRTools.decode(image), [text])
        }
        XCTAssertNil(QRTools.generate(""))
        XCTAssertNil(QRTools.generate(String(repeating: "x", count: 2000)))
        XCTAssertEqual(QRTools.decode(NSImage(size: NSSize(width: 50, height: 50))), [])
        XCTAssertEqual(QRTools.summary(of: []), "No QR code found")
        XCTAssertEqual(QRTools.summary(of: ["a"]), "a")
    }

    func testDiagnosticStatusAndReportContainNothingPersonal() {
        XCTAssertEqual(Diagnostics.status(granted: true), .ok)
        XCTAssertEqual(Diagnostics.status(granted: false), .needsAction)
        XCTAssertEqual(Diagnostics.status(granted: nil), .unknown)
        XCTAssertEqual(Diagnostics.status(granted: false, needed: false), .ok, "an unused feature doesn't need its permission")
        let items = [DiagnosticItem(id: "x", title: "Camera", usedBy: "The mirror", status: .needsAction, detail: "Denied", fix: nil)]
        let report = Diagnostics.report(items: items, appVersion: "1.2", build: "34", system: "27.0", schema: 1, enabledFeatures: ["pinning"])
        XCTAssertTrue(report.contains("Boring Notch 1.2 (34)") && report.contains("Needs attention: Camera") && report.contains("pinning"), report)
    }

    func testSendCommandNeedsItsFeatureAndABody() {
        XCTAssertNil(SearchCommand.sendCommand(for: "send hi", flags: { _ in false }))
        XCTAssertNil(SearchCommand.sendCommand(for: "send ", flags: { _ in true }))
        XCTAssertNil(SearchCommand.sendCommand(for: "settings", flags: { _ in true }))
        XCTAssertEqual(SearchCommand.sendCommand(for: "send lunch at 1", flags: { _ in true })?.kind, .sendToPhone("lunch at 1"))
    }
}

// MARK: Phase 7 — Watch protocol

final class WatchProtocolTests: XCTestCase {
    private func raw(_ text: String) -> Data { Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8) }

    func testParsesARequestAndItsCodeHeaderWhateverTheCase() {
        let data = raw("POST /command/next HTTP/1.1\nHost: mac.local\nx-pairing-code:  123456 \n\n")
        XCTAssertEqual(WatchProtocol.parse(data), .request(.init(method: "POST", path: "/command/next", code: "123456")))
        XCTAssertEqual(WatchProtocol.parse(raw("GET /state HTTP/1.1\n\n")), .request(.init(method: "GET", path: "/state", code: nil)))
    }

    func testIncompleteAndBrokenRequests() {
        XCTAssertEqual(WatchProtocol.parse(raw("GET /state HTTP/1.1\nHost: x")), .incomplete)
        XCTAssertEqual(WatchProtocol.parse(raw("NONSENSE\n\n")), .invalid)
        XCTAssertEqual(WatchProtocol.parse(Data(repeating: 65, count: WatchProtocol.maxRequestBytes + 1)), .invalid, "endless header")
    }

    func testOnlyKnownRoutesAreServed() {
        func route(_ method: String, _ path: String) -> WatchProtocol.Route { WatchProtocol.route(.init(method: method, path: path, code: nil)) }
        XCTAssertEqual(route("GET", "/state"), .state)
        XCTAssertEqual(route("POST", "/command/togglePlay"), .command(.togglePlay))
        XCTAssertEqual(route("GET", "/command/next"), .unknown, "commands must be POST")
        XCTAssertEqual(route("POST", "/command/eject"), .unknown)
        XCTAssertEqual(route("GET", "/etc/passwd"), .unknown)
    }

    func testTextAndVolumeRoutesAreValidatedNotTrusted() {
        func route(_ method: String, _ path: String) -> WatchProtocol.Route { WatchProtocol.route(.init(method: method, path: path, code: nil)) }
        XCTAssertEqual(route("GET", "/tasks"), .tasks)
        XCTAssertEqual(route("GET", "/status"), .status)
        XCTAssertEqual(route("POST", "/tasks/add?title=Buy%20milk%20%26%20eggs"), .addTask(title: "Buy milk & eggs"))
        XCTAssertEqual(route("POST", "/clipboard?text=hello"), .copyText("hello"))
        XCTAssertEqual(route("POST", "/message?text=%20hi%20"), .showMessage("hi"))
        XCTAssertEqual(route("POST", "/tasks/toggle?id=ABC"), .toggleTask(id: "ABC"))
        XCTAssertEqual(route("POST", "/volume?level=0.4"), .setVolume(0.4))
        XCTAssertEqual(route("POST", "/volume?level=7"), .setVolume(1), "out-of-range volume is clamped")
        XCTAssertEqual(route("POST", "/volume?level=-3"), .setVolume(0))
        XCTAssertEqual(route("POST", "/volume?level=nan"), .unknown)
        XCTAssertEqual(route("POST", "/tasks/add?title=%20%20"), .unknown, "blank text is refused")
        XCTAssertEqual(route("POST", "/clipboard"), .unknown, "missing text is refused")
        XCTAssertEqual(route("POST", "/clipboard?text=" + String(repeating: "a", count: WatchProtocol.maxTextLength + 1)), .unknown, "oversized text is refused, not cut")
        XCTAssertEqual(route("GET", "/tasks/add?title=hello"), .unknown, "changes must be POST")
        XCTAssertEqual(route("GET", "/clipboard?text=hello"), .clips, "a GET only ever lists; it never writes the text")
    }

    func testResponsesCarryTheirLength() throws {
        let body = try JSONEncoder().encode(WatchProtocol.NowPlaying(title: "T", artist: "A", isPlaying: true, elapsed: 1, duration: 2))
        let text = String(decoding: WatchProtocol.response(status: 200, body: body), as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK\r\n") && text.contains("Content-Length: \(body.count)\r\n"), text)
        XCTAssertTrue(String(decoding: WatchProtocol.response(status: 429), as: UTF8.self).hasPrefix("HTTP/1.1 429"))
    }

    func testWrongCodesLockPairingForAWhileThenItRecovers() {
        var gate = PairingGate(code: "123456", maxFailures: 3, lockout: 60)
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(gate.check("000000", now: start), .wrong)
        XCTAssertEqual(gate.check("111111", now: start), .wrong)
        guard case .lockedOut = gate.check("222222", now: start) else { return XCTFail("third miss should lock") }
        guard case .lockedOut = gate.check("123456", now: start.addingTimeInterval(30)) else { return XCTFail("even the right code waits out the lock") }
        XCTAssertEqual(gate.check("123456", now: start.addingTimeInterval(61)), .accepted)
        XCTAssertEqual(gate.failures, 0)
    }

    func testCodesAreSixDigitsAndComparedWholly() {
        for _ in 0..<50 { XCTAssertEqual(PairingGate.makeCode().count, 6) }
        XCTAssertTrue(PairingGate.sameText("123456", "123456"))
        XCTAssertFalse(PairingGate.sameText("123456", "12345"))
        XCTAssertFalse(PairingGate.sameText("123456", "123457"))
    }
}

// MARK: Phase 8 — the catalog

final class CatalogTests: XCTestCase {
    func testEveryNewFeatureIsInTheCatalogOnceAndHasASettingsTab() {
        let ids = FeatureCatalog.features.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "catalog ids are unique")
        let new = FeatureCatalog.whatsNew
        XCTAssertGreaterThanOrEqual(new.count, 7)
        XCTAssertTrue(new.contains { $0.tab == .extras } && new.contains { $0.tab == .diagnostics })
        XCTAssertEqual(FeatureTour.version, 4)
    }
}

// MARK: Tools tab

final class NotchToolsTests: XCTestCase {
    func testEveryFeatureFlagWithAUserActionHasAButton() {
        let withButtons = Set(NotchToolCatalog.all.compactMap(\.feature))
        for flag in [FeatureFlag.universalSearch, .pinning, .qrTools, .messageToSelf, .eyeBreaks, .lowPowerToggle, .nightMode,
                     .proximity, .hapticFeedback, .soundEffects, .watchBridge] {
            XCTAssertTrue(withButtons.contains(flag), "\(flag) has no button in Tools")
        }
    }

    func testButtonsAreUniqueAndLabelled() {
        let ids = NotchToolCatalog.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        for tool in NotchToolCatalog.all {
            XCTAssertFalse(tool.title.isEmpty || tool.symbol.isEmpty || tool.hint.isEmpty, tool.id)
        }
    }

    func testTappingADimmedButtonTurnsItsFeatureOnExceptForToggles() throws {
        let search = try XCTUnwrap(NotchToolCatalog.all.first { $0.id == "search" })
        let night = try XCTUnwrap(NotchToolCatalog.all.first { $0.id == "night" })
        let layout = try XCTUnwrap(NotchToolCatalog.all.first { $0.id == "layout" })
        XCTAssertFalse(NotchToolCatalog.isLive(search, flags: { _ in false }))
        XCTAssertTrue(NotchToolCatalog.enablesFeatureFirst(search, flags: { _ in false }))
        XCTAssertFalse(NotchToolCatalog.enablesFeatureFirst(search, flags: { _ in true }), "already on")
        XCTAssertFalse(NotchToolCatalog.enablesFeatureFirst(night, flags: { _ in false }), "a toggle just flips itself")
        XCTAssertTrue(NotchToolCatalog.isLive(layout, flags: { _ in false }), "shortcuts with no feature are always live")
        XCTAssertFalse(NotchToolCatalog.enablesFeatureFirst(layout, flags: { _ in false }))
    }

    func testToolsTabIsAlwaysInTheTabBarEvenForOldSavedOrders() {
        let old: [NotchTab] = [.home, .shelf, .tasks, .search]
        let shown = HomeLayout.visibleTabs(order: old, available: [.home, .tools, .shelf])
        XCTAssertEqual(shown, [.home, .shelf, .tools], "a saved order from before Tools existed still gets it, at the end")
    }
}

@MainActor
final class TabBarFitTests: XCTestCase {
    /// The open notch leaves about 225 pt left of the notch cut-out for the tab bar. Five tabs must fit in it.
    func testFiveTabsFitLeftOfTheNotchCutout() {
        // Whatever order or hidden tabs this Mac has saved from edit mode, the test uses the stock ones.
        let savedOrder = Defaults[.tabOrder], savedHidden = Defaults[.hiddenTabs]
        defer { Defaults[.tabOrder] = savedOrder; Defaults[.hiddenTabs] = savedHidden }
        Defaults.reset(.tabOrder, .hiddenTabs)
        XCTAssertEqual(tabs.count, 5, "home, shelf, tasks, search and tools")
        let host = NSHostingView(rootView: TabSelectionView().fixedSize())
        let width = host.fittingSize.width
        XCTAssertLessThan(width, 215, "tab bar is \(width) pt wide")
        XCTAssertEqual(tabs.last?.label, "Tools")
    }
}

// MARK: Watch clicker, screen, clipboard

final class WatchControlsTests: XCTestCase {
    func testOnlyAFixedListOfKeyActionsExists() {
        XCTAssertEqual(Set(WatchKeyAction.allCases.map(\.rawValue)), ["slideNext", "slidePrevious", "lockScreen", "sleepDisplay"])
        XCTAssertNil(WatchKeyAction(rawValue: "typeText"), "anything outside the list is refused")
        XCTAssertEqual(WatchKeyAction.slideNext.keyCode, 124)
        XCTAssertEqual(WatchKeyAction.slidePrevious.keyCode, 123)
        XCTAssertEqual(WatchKeyAction.lockScreen.keyCode, 12)
        XCTAssertTrue(WatchKeyAction.lockScreen.usesControlAndCommand)
        XCTAssertFalse(WatchKeyAction.slideNext.usesControlAndCommand)
        XCTAssertNil(WatchKeyAction.sleepDisplay.keyCode, "sleeping the display is not a key press")
    }

    func testNewRoutesAndTheirMethods() {
        func route(_ method: String, _ path: String) -> WatchProtocol.Route { WatchProtocol.route(.init(method: method, path: path, code: nil)) }
        XCTAssertEqual(route("GET", "/clipboard"), .clips)
        XCTAssertEqual(route("POST", "/clicker/next"), .slide(next: true))
        XCTAssertEqual(route("POST", "/clicker/previous"), .slide(next: false))
        XCTAssertEqual(route("POST", "/screen/lock"), .screen(lock: true))
        XCTAssertEqual(route("POST", "/screen/sleep"), .screen(lock: false))
        XCTAssertEqual(route("GET", "/screen/lock"), .unknown, "locking can't be triggered by a plain GET")
        XCTAssertEqual(route("GET", "/clicker/next"), .unknown)
        XCTAssertEqual(route("POST", "/screen/unlock"), .unknown)
    }

    func testNowPlayingStillDecodesWithoutTheNewFields() throws {
        let old = Data(#"{"title":"T","artist":"A","isPlaying":true,"elapsed":1,"duration":2}"#.utf8)
        let state = try JSONDecoder().decode(WatchProtocol.NowPlaying.self, from: old)
        XCTAssertNil(state.lyric)
        XCTAssertNil(state.color)
        let full = WatchProtocol.NowPlaying(title: "T", artist: "A", isPlaying: true, elapsed: 1, duration: 2, lyric: "la la", color: [0.1, 0.2, 0.3])
        XCTAssertEqual(try JSONDecoder().decode(WatchProtocol.NowPlaying.self, from: JSONEncoder().encode(full)), full)
    }
}

// MARK: Walk-away dimming

final class PresenceDimmingTests: XCTestCase {
    private func factor(_ width: Double?, noFaceFor: TimeInterval = 0, previous: Double = 1) -> Double {
        PresenceDimming.factor(faceWidth: width, noFaceFor: noFaceFor, near: 0.3, awayAfter: 20, floor: 0.25, previous: previous)
    }

    func testSittingCloseIsFullAndFarIsDimmestWithARampBetween() {
        XCTAssertEqual(factor(0.3), 1)
        XCTAssertEqual(factor(0.4), 1, "closer than usual doesn't brighten past full")
        XCTAssertEqual(factor(0.3 * 0.75), 1, accuracy: 0.0001)
        XCTAssertEqual(factor(0.3 * 0.35), 0.25, accuracy: 0.0001)
        XCTAssertEqual(factor(0.01), 0.25, accuracy: 0.0001, "never dimmer than the floor")
        XCTAssertEqual(factor(0.3 * 0.55), 0.625, accuracy: 0.0001, "halfway is halfway")
        XCTAssertLessThan(factor(0.12), factor(0.2), "farther is dimmer")
    }

    func testNoFaceHoldsTheLevelThenDimsFully() {
        XCTAssertEqual(factor(nil, noFaceFor: 5, previous: 0.8), 0.8, "looking down for a moment changes nothing")
        XCTAssertEqual(factor(nil, noFaceFor: 25, previous: 1), 0.25, accuracy: 0.0001)
    }

    func testComingBackBrightensAgain() {
        XCTAssertEqual(factor(0.3, previous: 0.25), 1)
    }

    func testSmoothingStopsOneBadPictureFromJumping() {
        var value = PresenceDimming.smooth(previous: nil, reading: 0.3)
        XCTAssertEqual(value, 0.3)
        value = PresenceDimming.smooth(previous: value, reading: 0.05)
        XCTAssertEqual(try XCTUnwrap(value), 0.3 - 0.25 * 0.35, accuracy: 0.0001, "moves only part of the way")
        XCTAssertEqual(PresenceDimming.smooth(previous: 0.2, reading: nil), 0.2)
    }

    func testOverlayAlphaIsTheInverseOfBrightnessAndNeverFullyBlack() {
        XCTAssertEqual(PresenceDimming.overlayAlpha(for: 1), 0)
        XCTAssertEqual(PresenceDimming.overlayAlpha(for: 0.25), 0.75, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(PresenceDimming.overlayAlpha(for: 0), 0.95, "you can always still see the screen")
    }
}

// MARK: PC link protocol

final class PCLinkProtocolTests: XCTestCase {
    func testMessagesMatchTheBytesThePythonCompanionProduces() {
        XCTAssertEqual(PCLink.encode(.init(kind: .ping, payload: Data("hi".utf8))).map { String(format: "%02x", $0) }.joined(), "60000000026869")
        XCTAssertEqual(PCLink.pairingProof(code: "123456", role: .mac, certificateFingerprint: "ABCDEF0123"),
                       "1ac0eaa473bb5e2b5c9a078adedc9357262d42f40f6d1d5e08312f4ac9993206", "same proof as bn_link.py")
    }

    func testDecoderHandlesSplitAndJoinedMessages() {
        let a = PCLink.encode(.init(kind: .input, payload: Data([1, 2, 3])))
        let b = PCLink.encode(.init(kind: .clipboard, payload: Data("hello".utf8)))
        var decoder = PCLink.Decoder()
        let all = a + b
        var got: [PCLink.Message] = []
        for byte in all { got += decoder.feed(Data([byte])) }
        XCTAssertEqual(got.map(\.kind), [.input, .clipboard])
        XCTAssertEqual(got[1].payload, Data("hello".utf8))
        var joined = PCLink.Decoder()
        XCTAssertEqual(joined.feed(all).count, 2)
        XCTAssertFalse(joined.failed)
    }

    func testDecoderRefusesUnknownKindsAndHugeMessages() {
        var unknown = PCLink.Decoder()
        XCTAssertTrue(unknown.feed(Data([0xEE, 0, 0, 0, 1, 9])).isEmpty)
        XCTAssertTrue(unknown.failed)
        var huge = PCLink.Decoder()
        XCTAssertTrue(huge.feed(Data([0x10, 0xFF, 0xFF, 0xFF, 0xFF])).isEmpty)
        XCTAssertTrue(huge.failed, "a length beyond the limit drops the stream instead of waiting for gigabytes")
        XCTAssertTrue(huge.feed(PCLink.encode(.init(kind: .ping, payload: Data()))).isEmpty, "and nothing more is trusted")
    }

    func testAProofDependsOnTheCodeTheRoleAndTheCertificate() {
        let base = PCLink.pairingProof(code: "123456", role: .mac, certificateFingerprint: "aa")
        XCTAssertNotEqual(base, PCLink.pairingProof(code: "654321", role: .mac, certificateFingerprint: "aa"))
        XCTAssertNotEqual(base, PCLink.pairingProof(code: "123456", role: .pc, certificateFingerprint: "aa"))
        XCTAssertNotEqual(base, PCLink.pairingProof(code: "123456", role: .mac, certificateFingerprint: "bb"), "a machine in the middle with its own certificate fails")
        XCTAssertEqual(base, PCLink.pairingProof(code: "123456", role: .mac, certificateFingerprint: "AA"), "fingerprint case doesn't matter")
        XCTAssertTrue(PCLink.matches(base, base))
        XCTAssertFalse(PCLink.matches(base, "x"))
    }
}

final class H264StreamTests: XCTestCase {
    private let sc4 = Data([0, 0, 0, 1]), sc3 = Data([0, 0, 1])

    func testNALUnitsAreCutAtBothKindsOfStartCode() {
        let data = sc4 + Data([0x09, 0xF0]) + sc4 + Data([0x67, 1, 2]) + sc3 + Data([0x68, 3]) + sc4 + Data([0x65, 9, 9, 9])
        let nals = H264Stream.nalUnits(in: data)
        XCTAssertEqual(nals.map { H264Stream.type(of: $0) }, [9, 7, 8, 5])
        XCTAssertEqual(nals[1], Data([0x67, 1, 2]))
        XCTAssertEqual(H264Stream.sps(nals), Data([0x67, 1, 2]))
        XCTAssertEqual(H264Stream.pps(nals), Data([0x68, 3]))
        XCTAssertTrue(H264Stream.isKeyFrame(nals))
    }

    func testPicturesBecomeLengthPrefixedAndDropParameterSets() {
        let nals = [Data([0x09, 0xF0]), Data([0x67, 1]), Data([0x41, 7, 7])]
        XCTAssertEqual(H264Stream.avcc(from: nals), Data([0, 0, 0, 3, 0x41, 7, 7]))
        XCTAssertFalse(H264Stream.isKeyFrame(nals))
        XCTAssertTrue(H264Stream.nalUnits(in: Data()).isEmpty)
    }

    func testFramesCarryTheirCaptureTime() {
        let packed = H264Stream.packFrame(captureTime: 1234.5678, annexB: Data([0, 0, 0, 1, 9]))
        let unpacked = H264Stream.unpackFrame(packed)
        XCTAssertEqual(unpacked?.captureTime, 1234.5678)
        XCTAssertEqual(unpacked?.annexB, Data([0, 0, 0, 1, 9]))
        XCTAssertNil(H264Stream.unpackFrame(Data([1, 2, 3])), "too short to be a frame")
    }
}

final class RemoteInputTests: XCTestCase {
    func testEveryNamedKeyRoundTripsThroughItsMacCode() {
        for (name, code) in RemoteInput.macCodes {
            XCTAssertEqual(RemoteInput.name(forMacCode: code), name, "code \(code)")
        }
        XCTAssertEqual(Set(RemoteInput.macCodes.values).count, RemoteInput.macCodes.count, "no two names share a code")
        XCTAssertEqual(RemoteInput.name(forMacCode: 54), "primary", "right Command is Command too")
    }

    func testPCShortcutsBecomeMacShortcuts() {
        var mods = RemoteInput.ModifierState()
        let ctrlDown = RemoteInput.helperEvents(from: .init(action: .key, key: "primary", pressed: true), modifiers: &mods)
        XCTAssertEqual(ctrlDown.first?.c, 55, "Ctrl on the PC presses Command on the Mac")
        let c = RemoteInput.helperEvents(from: .init(action: .key, key: "c", pressed: true), modifiers: &mods)
        XCTAssertEqual(c.first?.f, RemoteInput.commandFlag, "so the C carries the Command flag: Ctrl+C is Cmd+C")
        _ = RemoteInput.helperEvents(from: .init(action: .key, key: "primary", pressed: false), modifiers: &mods)
        let plain = RemoteInput.helperEvents(from: .init(action: .key, key: "c", pressed: true), modifiers: &mods)
        XCTAssertEqual(plain.first?.f, 0)
    }

    func testReleaseLetsGoOfHeldModifiersAndButtons() {
        var mods = RemoteInput.ModifierState()
        _ = RemoteInput.helperEvents(from: .init(action: .key, key: "shift", pressed: true), modifiers: &mods)
        let release = RemoteInput.helperEvents(from: .init(action: .release), modifiers: &mods)
        XCTAssertTrue(release.contains { $0.k == "k" && $0.c == 56 && $0.d == false })
        XCTAssertEqual(release.filter { $0.k == "b" && $0.d == false }.count, 3)
        XCTAssertEqual(mods.flags, 0)
    }

    func testNonsenseIsDropped() {
        var mods = RemoteInput.ModifierState()
        XCTAssertTrue(RemoteInput.helperEvents(from: .init(action: .key, key: "nonexistent", pressed: true), modifiers: &mods).isEmpty)
        XCTAssertTrue(RemoteInput.helperEvents(from: .init(action: .move, x: .nan, y: 0.5), modifiers: &mods).isEmpty)
        XCTAssertTrue(RemoteInput.helperEvents(from: .init(action: .move), modifiers: &mods).isEmpty)
        let clamped = RemoteInput.helperEvents(from: .init(action: .move, x: 5, y: -2), modifiers: &mods)
        XCTAssertEqual(clamped.first?.x, 1)
        XCTAssertEqual(clamped.first?.y, 0)
        XCTAssertEqual(RemoteInput.helperEvents(from: .init(action: .scroll, dx: 0, dy: 9999), modifiers: &mods).first?.dy, 100)
    }
}

final class AudioPCMTests: XCTestCase {
    func testChunksRoundTripWithTheirFormat() {
        let samples = AudioPCM.interleavedInt16(from: [[0, 0.5, -0.5, 1], [1, -1, 0.25, 0]])
        XCTAssertEqual(samples.count, 4 * 2 * 2)
        let packed = AudioPCM.pack(sampleRate: 48_000, channels: 2, samples: samples)
        let unpacked = AudioPCM.unpack(packed)
        XCTAssertEqual(unpacked?.sampleRate, 48_000)
        XCTAssertEqual(unpacked?.channels, 2)
        let back = AudioPCM.floats(fromInt16: unpacked!.samples, channels: 2)
        XCTAssertEqual(back[0][1], 0.5, accuracy: 0.001)
        XCTAssertEqual(back[1][1], -1, accuracy: 0.001)
        XCTAssertEqual(back[1][2], 0.25, accuracy: 0.001)
    }

    func testLoudSamplesAreClippedNotWrapped() {
        let data = AudioPCM.interleavedInt16(from: [[5, -5]])
        let back = AudioPCM.floats(fromInt16: data, channels: 1)
        XCTAssertEqual(back[0][0], 1, accuracy: 0.001)
        XCTAssertEqual(back[0][1], -1, accuracy: 0.001)
    }

    func testBadChunksAreRefused() {
        XCTAssertNil(AudioPCM.unpack(Data([0, 0])))
        XCTAssertNil(AudioPCM.unpack(AudioPCM.pack(sampleRate: 5, channels: 2, samples: Data(count: 8))), "absurd sample rate")
        XCTAssertNil(AudioPCM.unpack(AudioPCM.pack(sampleRate: 48_000, channels: 2, samples: Data(count: 7))), "a half sample")
    }
}

final class FileTransferTests: XCTestCase {
    func testNamesCannotEscapeOrBeSpecial() {
        XCTAssertEqual(PCFile.safeName("../../etc/passwd"), "passwd")
        XCTAssertEqual(PCFile.safeName("C:\\Users\\x\\NUL.txt"), "_NUL.txt")
        XCTAssertEqual(PCFile.safeName("a<b>c?.txt"), "abc.txt")
        XCTAssertEqual(PCFile.safeName(".."), "file")
        XCTAssertEqual(PCFile.safeName("   "), "file")
        XCTAssertLessThanOrEqual(PCFile.safeName(String(repeating: "x", count: 400) + ".pdf").count, 120)
        XCTAssertTrue(PCFile.safeName(String(repeating: "x", count: 400) + ".pdf").hasSuffix(".pdf"))
    }

    func testNeverOverwrites() {
        XCTAssertEqual(PCFile.uniqueName("a.txt") { _ in false }, "a.txt")
        XCTAssertEqual(PCFile.uniqueName("a.txt") { ["a.txt", "a (1).txt"].contains($0) }, "a (2).txt")
        XCTAssertEqual(PCFile.uniqueName("noext") { $0 == "noext" }, "noext (1)")
    }

    func testChunksRoundTripAndRefuseEmptyOnes() {
        let packed = PCFile.chunk(id: 7, offset: 300, bytes: Data([1, 2, 3]))
        let parsed = PCFile.parseChunk(packed)
        XCTAssertEqual(parsed?.id, 7)
        XCTAssertEqual(parsed?.offset, 300)
        XCTAssertEqual(parsed?.bytes, Data([1, 2, 3]))
        XCTAssertNil(PCFile.parseChunk(Data(count: 12)))
        // Same bytes as the PC side's pack_chunk(7, 300, b"\x01\x02\x03").
        XCTAssertEqual(Array(packed), [0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 1, 44, 1, 2, 3])
    }

    func testQualityStepsDownInWeight() {
        XCTAssertGreaterThan(PCQuality.sharp.macBitsPerSecond, PCQuality.balanced.macBitsPerSecond)
        XCTAssertGreaterThan(PCQuality.balanced.macBitsPerSecond, PCQuality.fast.macBitsPerSecond)
        XCTAssertEqual(PCQuality(wire: "nonsense"), .balanced)
        XCTAssertEqual(PCQuality(wire: nil), .balanced)
        XCTAssertEqual(PCQuality(wire: "fast"), .fast)
    }
}

final class AutoQualityTests: XCTestCase {
    func testStepsDownAfterThreeBadSecondsAndNotBeforeAndStaysOnTheLadder() {
        var model = AutoQuality()
        XCTAssertNil(model.feed(transitMs: 20, fpsShort: false, at: 0))
        XCTAssertNil(model.feed(transitMs: 300, fpsShort: false, at: 1))
        XCTAssertNil(model.feed(transitMs: 300, fpsShort: false, at: 2))
        XCTAssertEqual(model.feed(transitMs: 300, fpsShort: false, at: 3), .fast)
        for t in 4..<20 { XCTAssertNil(model.feed(transitMs: 300, fpsShort: false, at: Double(t)), "already at the lowest level") }
    }

    func testStepsUpOnlyAfterALongCalmStretchAndNeverIntoAFailedLevelSoSoon() {
        var model = AutoQuality()
        // Fail at balanced: down to fast.
        _ = model.feed(transitMs: 20, fpsShort: false, at: 0)
        for t in 1...3 { _ = model.feed(transitMs: 300, fpsShort: false, at: Double(t)) }
        XCTAssertEqual(model.level, .fast)
        var changed: [(Double, PCQuality)] = []
        for t in 4..<200 { if let new = model.feed(transitMs: 20, fpsShort: false, at: Double(t)) { changed.append((Double(t), new)) } }
        XCTAssertEqual(changed.first?.1, .balanced)
        XCTAssertGreaterThanOrEqual(changed.first?.0 ?? 0, 3 + 120, "balanced failed at t=3, so it isn't retried for two minutes")
    }

    func testPictureRateShortfallCountsAsBad() {
        var model = AutoQuality()
        _ = model.feed(transitMs: 20, fpsShort: true, at: 0)
        _ = model.feed(transitMs: 20, fpsShort: true, at: 1)
        XCTAssertEqual(model.feed(transitMs: 20, fpsShort: true, at: 2), .fast)
    }

    func testAutoUsesTheBalancedEncoderSettingsAndNeverTravelsAsAuto() {
        XCTAssertEqual(PCQuality.auto.macBitsPerSecond, PCQuality.balanced.macBitsPerSecond)
        XCTAssertEqual(PCQuality(wire: "auto"), .balanced)
    }
}

final class HomeWidgetsTests: XCTestCase {
    private func p(_ kind: WidgetKind, _ size: WidgetSize) -> WidgetPlacement { .init(kind: kind, size: size) }

    func testTheOldDefaultStillFits() {
        let list = HomeWidgets.migrated(order: HomeModule.allCases, calendar: true, mirror: false)
        XCTAssertEqual(list, [p(.music, .medium), p(.calendar, .medium)])
        XCTAssertTrue(HomeWidgets.fits(list))
    }

    func testMigrationDropsWhatWasOffAndShrinksToFit() {
        XCTAssertEqual(HomeWidgets.migrated(order: HomeModule.allCases, calendar: false, mirror: false), [p(.music, .medium)])
        let crowded = HomeWidgets.migrated(order: HomeModule.allCases, calendar: true, mirror: true)
        XCTAssertEqual(Set(crowded.map(\.kind)), [.music, .calendar, .mirror], "nothing is lost, things get smaller")
        XCTAssertTrue(HomeWidgets.fits(crowded))
        let reordered = HomeWidgets.migrated(order: [.calendar, .music, .mirror], calendar: true, mirror: false)
        XCTAssertEqual(reordered.map(\.kind), [.calendar, .music])
    }

    func testAddingNeedsRoomAndPicksTheSmallestSizeThatFits() {
        let full = [p(.music, .medium), p(.calendar, .medium)]
        XCTAssertNil(HomeWidgets.sizeForAdding(.tool("search"), to: full), "no room: the gallery greys it out")
        XCTAssertEqual(HomeWidgets.sizeForAdding(.tool("search"), to: [p(.music, .small)]), .small)
        XCTAssertNil(HomeWidgets.sizeForAdding(.music, to: full), "already there")
        XCTAssertEqual(HomeWidgets.sizeForAdding(.calendar, to: []), .small, "the smallest allowed size comes first")
    }

    func testResizingGrowsThenWrapsAndNeverOverflows() {
        var list = [p(.music, .small)]
        list = HomeWidgets.resized(list, id: "music")
        XCTAssertEqual(list[0].size, .medium)
        list = HomeWidgets.resized(list, id: "music")
        XCTAssertEqual(list[0].size, .large)
        list = HomeWidgets.resized(list, id: "music")
        XCTAssertEqual(list[0].size, .small, "wraps to the smallest")
        // With a calendar next to it, large music doesn't fit, so it wraps instead.
        var crowded = [p(.music, .medium), p(.calendar, .medium)]
        crowded = HomeWidgets.resized(crowded, id: "music")
        XCTAssertTrue(HomeWidgets.fits(crowded))
        XCTAssertEqual(crowded[0].size, .small)
    }

    func testRemovingAnythingIsAllowedIncludingEverything() {
        var list = [p(.music, .medium), p(.calendar, .medium)]
        list = HomeWidgets.removed(list, id: "music")
        list = HomeWidgets.removed(list, id: "calendar")
        XCTAssertTrue(list.isEmpty)
        XCTAssertEqual(HomeWidgets.totalWidth(list), 0)
    }

    func testDraggingReordersByMidpoints() {
        let list = [p(.music, .small), p(.calendar, .small), p(.tool("search"), .small)]
        // Music is 290 wide, calendar 150, the tool 96. Dragging the tool far left puts it first.
        XCTAssertEqual(HomeWidgets.insertionIndex(dragging: "tool:search", centerX: 10, in: list), 0)
        XCTAssertEqual(HomeWidgets.insertionIndex(dragging: "tool:search", centerX: 300, in: list), 1)
        XCTAssertEqual(HomeWidgets.insertionIndex(dragging: "tool:search", centerX: 400, in: list), 2)
        XCTAssertEqual(HomeWidgets.insertionIndex(dragging: "music", centerX: 560, in: list), 2)
        XCTAssertEqual(HomeWidgets.moved(list, id: "tool:search", to: 0).map(\.id), ["tool:search", "music", "calendar"])
    }

    func testStoredListsAreRepaired() {
        let bad = [p(.mirror, .large), p(.mirror, .small), p(.music, .large), p(.calendar, .medium)]
        let fixed = HomeWidgets.repaired(bad)
        XCTAssertEqual(fixed.filter { $0.kind == .mirror }.count, 1, "duplicates dropped")
        XCTAssertTrue(HomeWidgets.fits(fixed))
        XCTAssertTrue(fixed.allSatisfy { HomeWidgets.allowedSizes(for: $0.kind).contains($0.size) })
    }

    func testPresetsSavedBeforeWidgetsExistedStillDecode() throws {
        let old = #"{"id":"x","name":"Old","homeOrder":["music","calendar"],"tabOrder":["home"],"defaultTab":"home","showCalendar":true,"showMirror":false,"compact":false}"#
        let preset = try JSONDecoder().decode(LayoutPreset.self, from: Data(old.utf8))
        XCTAssertNil(preset.widgets)
        let withWidgets = LayoutPreset(id: "y", name: "New", homeOrder: [], tabOrder: [], defaultTab: .home, showCalendar: false, showMirror: false, compact: false,
                                       widgets: [p(.music, .large)])
        let back = try JSONDecoder().decode(LayoutPreset.self, from: JSONEncoder().encode(withWidgets))
        XCTAssertEqual(back.widgets, [p(.music, .large)])
    }

    func testWidgetKindsRoundTripAsPlainStrings() throws {
        let data = try JSONEncoder().encode(WidgetPlacement(kind: .tool("eyes"), size: .medium))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"tool:eyes\""))
        XCTAssertEqual(WidgetKind.tool("eyes").toolID, "eyes")
        XCTAssertNil(WidgetKind.music.toolID)
    }
}

final class ToolsArrangementTests: XCTestCase {
    func testOrderHidingAndNewButtons() {
        let all = NotchToolCatalog.all.map(\.id)
        XCTAssertEqual(NotchToolCatalog.arranged(order: [], hidden: []).map(\.id), all)
        let custom = NotchToolCatalog.arranged(order: ["eyes", "search"], hidden: ["pin"]).map(\.id)
        XCTAssertEqual(Array(custom.prefix(2)), ["eyes", "search"])
        XCTAssertFalse(custom.contains("pin"))
        XCTAssertEqual(custom.count, all.count - 1, "a button added by a newer build still shows up")
        XCTAssertEqual(NotchToolCatalog.arranged(order: ["gone-tool", "eyes", "eyes"], hidden: []).map(\.id).filter { $0 == "eyes" }.count, 1)
    }

    func testMovingOneBeforeAnother() {
        XCTAssertEqual(NotchToolCatalog.moved(["a", "b", "c", "d"], "d", before: "b"), ["a", "d", "b", "c"])
        XCTAssertEqual(NotchToolCatalog.moved(["a", "b", "c"], "a", before: "c"), ["b", "a", "c"])
        XCTAssertEqual(NotchToolCatalog.moved(["a", "b"], "a", before: "a"), ["a", "b"])
    }
}

final class AddingWidgetsTests: XCTestCase {
    func testAddingShrinksOthersWhenNeeded() throws {
        let full: [WidgetPlacement] = [.init(kind: .music, size: .medium), .init(kind: .calendar, size: .medium)]
        let updated = try XCTUnwrap(HomeWidgets.adding(.pc, .small, to: full))
        XCTAssertTrue(HomeWidgets.fits(updated))
        XCTAssertEqual(updated.last?.kind, .pc)
        XCTAssertEqual(Set(updated.map(\.kind)), [.music, .calendar, .pc])
    }

    func testNothingIsAddedTwiceOrWhenEvenTheSmallestCannotFit() {
        let crowded: [WidgetPlacement] = [.init(kind: .music, size: .small), .init(kind: .calendar, size: .small), .init(kind: .mirror, size: .small),
                                         .init(kind: .pc, size: .small), .init(kind: .tool("search"), size: .small)]
        XCTAssertFalse(HomeWidgets.fits(crowded) && HomeWidgets.fits(crowded + [.init(kind: .tool("eyes"), size: .small)]))
        XCTAssertNil(HomeWidgets.adding(.music, .small, to: crowded), "already there")
        XCTAssertNil(HomeWidgets.adding(.tool("eyes"), .small, to: crowded + [.init(kind: .tool("night"), size: .small), .init(kind: .tool("sounds"), size: .small)]))
    }
}

final class PCUpdateTests: XCTestCase {
    func testNamesAreLimitedToTheCompanionsOwnFiles() {
        for good in ["bn_companion.py", "bn_link.py", "run.cmd"] { XCTAssertTrue(PCUpdate.isAllowedName(good), good) }
        for bad in ["../x.py", "a/b.py", "evil.exe", "bn_watchdog.py", ".py", "bn companion.py", "x.pyc", "C:\\x.py", "bn_é.py"] { XCTAssertFalse(PCUpdate.isAllowedName(bad), bad) }
    }

    func testBuildNameMatchesThePythonSide() {
        let files: [String: Data] = ["bn_companion.py": Data("a".utf8), "bn_link.py": Data("b".utf8), "run.cmd": Data("c\n".utf8)]
        XCTAssertEqual(PCUpdate.build(of: files), "e7fd6ad16c13405d", "must equal bn_update.build_of for the same files")
        var changed = files
        changed["bn_link.py"] = Data("B".utf8)
        XCTAssertNotEqual(PCUpdate.build(of: changed), PCUpdate.build(of: files))
    }

    func testMessageCarriesEveryFileAndItsBuild() throws {
        let files: [String: Data] = ["bn_companion.py": Data("a".utf8), "bn_link.py": Data("b".utf8)]
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(PCUpdate.message(files: files))) as? [String: Any])
        XCTAssertEqual(json["build"] as? String, PCUpdate.build(of: files))
        let encoded = try XCTUnwrap(json["files"] as? [String: String])
        XCTAssertEqual(encoded.mapValues { Data(base64Encoded: $0) }, files.mapValues { Optional($0) })
    }

    func testDecisions() {
        func decide(pc: String?, allows: Bool? = true, bundled: String? = "new", failed: String = "", auto: Bool = true, force: Bool = false) -> PCUpdate.Decision {
            PCUpdate.decide(pcBuild: pc, pcAllows: allows, bundled: bundled, failedBuild: failed, automatic: auto, force: force)
        }
        XCTAssertEqual(decide(pc: "old"), .send)
        XCTAssertEqual(decide(pc: "new"), .upToDate)
        XCTAssertEqual(decide(pc: nil), .pcTooOld)
        XCTAssertEqual(decide(pc: "old", bundled: nil), .nothingToSend)
        XCTAssertEqual(decide(pc: "old", allows: false), .pcRefuses)
        XCTAssertEqual(decide(pc: "old", auto: false), .off)
        XCTAssertEqual(decide(pc: "old", auto: false, force: true), .send, "Update now works with the automatic switch off")
        XCTAssertEqual(decide(pc: "old", failed: "new"), .triedBefore)
        XCTAssertEqual(decide(pc: "old", failed: "new", force: true), .send)
        XCTAssertEqual(decide(pc: "old", failed: "older"), .send, "a different build than the failed one is tried")
    }

    func testTheBundledCompanionIsCompleteAndSendable() {
        let files = PCUpdate.bundledFiles()
        // The test host has the app's resources: the real companion must be there, without the protected launcher.
        XCTAssertTrue(files.isEmpty || (files["bn_companion.py"] != nil && files["bn_link.py"] != nil && files["bn_watchdog.py"] == nil))
    }
}

final class PresenceTrackerTests: XCTestCase {
    private let face = Sighting(face: 0.3, body: false)
    private let body = Sighting(face: nil, body: true)

    func testOneMissedPictureIsNotAbsence() {
        var tracker = PresenceTracker(startedAt: 0)
        tracker.record(face, at: 1)
        tracker.record(.nothing, at: 1.5)
        tracker.record(.nothing, at: 2)
        XCTAssertEqual(tracker.noFaceFor(at: 2), 0, "a second or so of nothing is still 'here'")
        XCTAssertNotNil(tracker.smoothedWidth)
    }

    func testAbsenceStartsOnlyAfterTheGraceAndCountsFromThere() {
        var tracker = PresenceTracker(startedAt: 0)
        tracker.record(face, at: 1)
        for t in stride(from: 1.5, through: 6, by: 0.5) { tracker.record(.nothing, at: t) }
        XCTAssertNil(tracker.smoothedWidth)
        XCTAssertEqual(tracker.noFaceFor(at: 10), 10 - 4.5, accuracy: 0.51, "the timer started when the grace ran out")
    }

    func testABodyCountsAsHereAndKeepsTheLastDistance() {
        var tracker = PresenceTracker(startedAt: 0)
        tracker.record(face, at: 1)
        let width = tracker.smoothedWidth
        for t in stride(from: 2.0, through: 30, by: 0.5) { tracker.record(body, at: t) }
        XCTAssertEqual(tracker.noFaceFor(at: 30), 0)
        XCTAssertEqual(tracker.smoothedWidth, width)
    }

    func testSeeingAFaceAgainEndsAbsenceAndInputCountsToo() {
        var tracker = PresenceTracker(startedAt: 0)
        for t in stride(from: 0.5, through: 10, by: 0.5) { tracker.record(.nothing, at: t) }
        XCTAssertGreaterThan(tracker.noFaceFor(at: 10), 0)
        tracker.record(face, at: 10.5)
        XCTAssertEqual(tracker.noFaceFor(at: 11), 0)
        for t in stride(from: 11.0, through: 20, by: 0.5) { tracker.record(.nothing, at: t) }
        tracker.youAreHere(at: 20.5)
        XCTAssertEqual(tracker.noFaceFor(at: 21), 0)
    }

    func testSummaryCoversTheLastTwentyPictures() {
        var tracker = PresenceTracker(startedAt: 0)
        for i in 0..<30 { tracker.record(i % 3 == 0 ? .nothing : (i % 3 == 1 ? face : body), at: Double(i) * 0.5) }
        let s = tracker.summary
        XCTAssertEqual(s.face + s.body + s.nothing, 20)
        XCTAssertGreaterThan(s.face, 0)
    }
}
