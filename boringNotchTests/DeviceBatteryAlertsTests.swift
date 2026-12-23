//
//  DeviceBatteryAlertsTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class DeviceBatteryAlertsTests: XCTestCase {
    func testWarnsOncePerThreshold() {
        var tracker = DeviceBatteryTracker()
        XCTAssertNil(tracker.evaluate(["main": 50]))
        XCTAssertEqual(tracker.evaluate(["main": 19]), .low(level: 19, minutesLeft: nil))
        XCTAssertNil(tracker.evaluate(["main": 18]))
        XCTAssertEqual(tracker.evaluate(["main": 9]), .low(level: 9, minutesLeft: nil))
        XCTAssertNil(tracker.evaluate(["main": 8]))
    }

    func testJumpStraightToTenWarnsOnceForBoth() {
        var tracker = DeviceBatteryTracker()
        XCTAssertEqual(tracker.evaluate(["left": 8, "right": 40]), .low(level: 8, minutesLeft: nil))
        XCTAssertNil(tracker.evaluate(["left": 7, "right": 40]))
    }

    func testRearmsAfterCharging() {
        var tracker = DeviceBatteryTracker()
        XCTAssertEqual(tracker.evaluate(["main": 15]), .low(level: 15, minutesLeft: nil))
        XCTAssertNil(tracker.evaluate(["main": 60]))
        XCTAssertEqual(tracker.evaluate(["main": 19]), .low(level: 19, minutesLeft: nil))
    }

    func testChargedOnlyWhenReaching100FromBelow() {
        var tracker = DeviceBatteryTracker()
        XCTAssertNil(tracker.evaluate(["main": 100]))
        XCTAssertNil(tracker.evaluate(["main": 100]))
        XCTAssertNil(tracker.evaluate(["main": 90]))
        XCTAssertEqual(tracker.evaluate(["main": 100]), .charged(parts: ["main"]))
    }

    func testPrimaryLevelIgnoresCase() {
        XCTAssertEqual(DeviceBatteryTracker.primaryLevel(["left": 80, "right": 60, "case": 5]), 60)
        XCTAssertNil(DeviceBatteryTracker.primaryLevel(["case": 5]))
    }

    func testPrimeDoesNotAlertButRemembers() {
        var tracker = DeviceBatteryTracker()
        tracker.prime(["main": 12])
        XCTAssertNil(tracker.evaluate(["main": 11]))
    }

    func testPredictsTimeLeftFromDrainRate() throws {
        var tracker = DeviceBatteryTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)
        // 5% every 10 minutes = 30%/h.
        for (minute, level) in [(0, 40), (10, 35), (20, 30), (30, 25)] {
            _ = tracker.evaluate(["main": level], at: start.addingTimeInterval(Double(minute) * 60))
        }
        XCTAssertEqual(try XCTUnwrap(tracker.drainPerHour), 30, accuracy: 0.5)
        let alert = tracker.evaluate(["main": 20], at: start.addingTimeInterval(40 * 60))
        XCTAssertEqual(alert, .low(level: 20, minutesLeft: 40))
    }

    func testNoPredictionWithoutHistoryOrWhenCharging() {
        var tracker = DeviceBatteryTracker()
        let start = Date(timeIntervalSince1970: 2_000_000)
        _ = tracker.evaluate(["main": 30], at: start)
        _ = tracker.evaluate(["main": 29], at: start.addingTimeInterval(120))
        XCTAssertNil(tracker.drainPerHour, "too little time has passed")
        for minute in [10, 20, 30] { _ = tracker.evaluate(["main": 30 + minute], at: start.addingTimeInterval(Double(minute) * 60)) }
        XCTAssertNil(tracker.drainPerHour, "rising level is not a drain")
    }

    func testDescribe() {
        XCTAssertEqual(DeviceBatteryTracker.describe(minutes: 40), "about 40 min left")
        XCTAssertEqual(DeviceBatteryTracker.describe(minutes: 95), "about 1 h 35 min left")
    }

    func testChargedPerPartAndMissingCaseIsNotAReset() {
        var tracker = DeviceBatteryTracker()
        XCTAssertNil(tracker.evaluate(["left": 90, "right": 95, "case": 60]))
        // Left reaches 100; the case stops reporting this time.
        XCTAssertEqual(tracker.evaluate(["left": 100, "right": 96]), .charged(parts: ["left"]))
        // The case comes back at 100: reported once, as the case.
        XCTAssertEqual(tracker.evaluate(["left": 100, "right": 100, "case": 100]), .charged(parts: ["right", "case"]))
        XCTAssertNil(tracker.evaluate(["left": 100, "right": 100, "case": 100]))
    }

    func testLearnedRateGivesAnEstimateImmediately() {
        let tracker = DeviceBatteryTracker(learnedRate: 20)
        XCTAssertEqual(tracker.minutesLeft(from: 80), 240)
        XCTAssertNil(DeviceBatteryTracker().minutesLeft(from: 80))
        XCTAssertEqual(DeviceBatteryTracker.describeWorks(minutes: 90), "works for about 1 h 30 min")
    }

    func testMeasuredRateIsBlendedIntoTheLearnedOne() throws {
        var tracker = DeviceBatteryTracker(learnedRate: 20)
        let start = Date(timeIntervalSince1970: 3_000_000)
        for (minute, level) in [(0, 70), (10, 65), (20, 60), (30, 55)] {
            _ = tracker.evaluate(["main": level], at: start.addingTimeInterval(Double(minute) * 60))
        }
        let learned = try XCTUnwrap(tracker.learnedRate)
        XCTAssertGreaterThan(learned, 20)
        XCTAssertLessThan(learned, 30)
    }
}
