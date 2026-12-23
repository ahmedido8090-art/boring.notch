//
//  TransferMathTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class TransferMathTests: XCTestCase {
    func testSpeedAndETA() throws {
        var estimator = SpeedEstimator()
        let start = Date()
        estimator.add(0, at: start)
        estimator.add(1_000, at: start.addingTimeInterval(1))
        let speed = try XCTUnwrap(estimator.unitsPerSecond)
        XCTAssertEqual(speed, 1_000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(estimator.eta(remaining: 5_000)), 5, accuracy: 0.001)
    }

    func testSmoothingAndTooCloseSamples() throws {
        var estimator = SpeedEstimator()
        let start = Date()
        estimator.add(0, at: start)
        estimator.add(100, at: start.addingTimeInterval(0.1)) // ignored: under minimumInterval
        XCTAssertNil(estimator.unitsPerSecond)
        estimator.add(1_000, at: start.addingTimeInterval(1))
        estimator.add(1_000, at: start.addingTimeInterval(2)) // stalled
        let speed = try XCTUnwrap(estimator.unitsPerSecond)
        XCTAssertEqual(speed, 700, accuracy: 0.001) // 1000 + 0.3 * (0 - 1000)
    }

    func testNoETAWithoutSpeed() {
        XCTAssertNil(SpeedEstimator().eta(remaining: 10))
    }

    func testUniqueDestination() {
        let folder = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/a.zip", "/tmp/x/a 2.zip"]
        let url = FileActions.uniqueDestination(for: "a.zip", in: folder) { taken.contains($0.path) }
        XCTAssertEqual(url.lastPathComponent, "a 3.zip")
    }

    func testMarkdownLinkEscapesBrackets() {
        let url = URL(fileURLWithPath: "/tmp/a[1].txt")
        XCTAssertEqual(FileActions.markdownLink(for: url), "[a\\[1\\].txt](file:///tmp/a%5B1%5D.txt)")
    }
}

final class PerformanceGovernorTests: XCTestCase {
    func testSaverDecision() {
        typealias G = PerformanceGovernor
        XCTAssertFalse(G.shouldSave(mode: .auto, onBattery: false, lowPowerMode: false, thermal: .nominal))
        XCTAssertTrue(G.shouldSave(mode: .auto, onBattery: true, lowPowerMode: false, thermal: .nominal))
        XCTAssertTrue(G.shouldSave(mode: .auto, onBattery: false, lowPowerMode: true, thermal: .nominal))
        XCTAssertTrue(G.shouldSave(mode: .auto, onBattery: false, lowPowerMode: false, thermal: .serious))
        XCTAssertFalse(G.shouldSave(mode: .full, onBattery: true, lowPowerMode: true, thermal: .critical))
        XCTAssertTrue(G.shouldSave(mode: .saver, onBattery: false, lowPowerMode: false, thermal: .nominal))
    }
}
