//
//  MusicAnalysisTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class MusicAnalysisTests: XCTestCase {
    func testTempoFromSteadyBeats() throws {
        var tracker = TempoTracker()
        for i in 0..<10 { tracker.registerBeat(at: Double(i) * 0.5) } // 120 BPM
        XCTAssertEqual(try XCTUnwrap(tracker.bpm), 120, accuracy: 1)
        XCTAssertGreaterThan(tracker.confidence, 0.9)
        XCTAssertGreaterThan(tracker.pulse(at: 4.5 + 0.5), 0.9) // on the next predicted beat
        XCTAssertLessThan(tracker.pulse(at: 4.5 + 0.25), 0.1)   // half-way between beats
    }

    func testTempoFoldsFastBeatsIntoRange() throws {
        var tracker = TempoTracker()
        for i in 0..<12 { tracker.registerBeat(at: Double(i) * 0.25) } // 240 BPM → 120
        XCTAssertEqual(try XCTUnwrap(tracker.bpm), 120, accuracy: 1)
    }

    func testIrregularBeatsGiveNoPulse() {
        var tracker = TempoTracker()
        for t in [0.0, 0.31, 0.95, 1.2, 2.1, 2.3, 3.4] { tracker.registerBeat(at: t) }
        XCTAssertLessThan(tracker.confidence, 0.65)
        XCTAssertEqual(tracker.pulse(at: 3.6), 0)
    }

    func testDropFiresAfterBreakdownOnly() {
        var detector = DropDetector()
        var fired: [Double] = []
        var t = 0.0
        func run(seconds: Double, bass: Float, mean: Float) {
            let end = t + seconds
            while t < end {
                if detector.update(now: t, bassDB: bass, meanDB: mean) { fired.append(t) }
                t += 1.0 / 60
            }
        }
        run(seconds: 20, bass: -20, mean: -30)   // steady verse
        run(seconds: 3, bass: -45, mean: -48)    // breakdown
        run(seconds: 1, bass: -10, mean: -22)    // the drop
        run(seconds: 5, bass: -10, mean: -22)
        XCTAssertEqual(fired.count, 1)
        XCTAssertEqual(try XCTUnwrap(fired.first), 23, accuracy: 0.2)
    }

    func testSteadyMusicNeverDrops() {
        var detector = DropDetector()
        var count = 0
        for i in 0..<(60 * 30) where detector.update(now: Double(i) / 60, bassDB: -20 + Float(i % 7), meanDB: -30) { count += 1 }
        XCTAssertEqual(count, 0)
    }

    func testMoodSeparatesBassyFromAiry() {
        var bassy = MoodAnalyzer()
        var airy = MoodAnalyzer()
        for i in 0..<300 {
            let wobble = Float(i % 2) * 6
            bassy.update(bandsDB: (0..<24).map { $0 < 4 ? -14 + wobble : -45 })
            airy.update(bandsDB: (0..<24).map { $0 > 10 ? -30 : -52 })
        }
        XCTAssertEqual(bassy.character, .driving)
        XCTAssertEqual(bassy.suggestedStyle(), .bars)
        XCTAssertEqual(airy.character, .airy)
        XCTAssertEqual(airy.suggestedStyle(), .wave)
    }

    func testStyleSelectorHasHysteresis() {
        var selector = StyleSelector()
        XCTAssertEqual(selector.update(recommended: .bars, now: 0), .bars)
        XCTAssertEqual(selector.update(recommended: .wave, now: 5), .bars)    // not settled
        XCTAssertEqual(selector.update(recommended: .wave, now: 12), .bars)   // settled but dwell not over
        XCTAssertEqual(selector.update(recommended: .wave, now: 26), .wave)
        XCTAssertEqual(selector.update(recommended: .bars, now: 27), .wave)   // flip-flop ignored
    }

    func testKaraokeFillIsMonotonicAndHoldsBetweenWords() {
        let words = "hello wonderful world".split(separator: " ")
        var last = -1.0
        for step in 0...100 {
            let value = KaraokeTiming.fill(at: Double(step) / 100, words: words)
            XCTAssertGreaterThanOrEqual(value, last)
            last = value
        }
        XCTAssertEqual(KaraokeTiming.fill(at: 0, words: words), 0)
        XCTAssertEqual(KaraokeTiming.fill(at: 1, words: words), 1, accuracy: 0.0001)
        // Real timings: the second word starts late, so the fill waits at the first word's end.
        let widths = words.map { Double($0.count) + 0.6 }
        let first = widths[0] / widths.reduce(0, +)
        XCTAssertEqual(KaraokeTiming.fill(at: 0.45, words: words, lineDuration: 4, wordStarts: [0, 2, 3]), first, accuracy: 0.001)
    }
}

final class LRCParserTests: XCTestCase {
    func testPlainLinesAndMultipleStamps() {
        let lines = LRCParser.parse("[ar:Someone]\n[00:10.50] Hello\n[00:05.00][01:00.25]Again\n[bad] nope")
        XCTAssertEqual(lines.map(\.text), ["Again", "Hello", "Again"])
        XCTAssertEqual(lines.map(\.time), [5.0, 10.5, 60.25])
    }

    func testThreeDigitMilliseconds() {
        XCTAssertEqual(LRCParser.parse("[00:01.250] x").first?.time ?? 0, 1.25, accuracy: 0.0001)
        XCTAssertEqual(LRCParser.parse("[00:01.5] x").first?.time ?? 0, 1.5, accuracy: 0.0001)
    }

    func testEnhancedWordStamps() throws {
        let line = try XCTUnwrap(LRCParser.parse("[00:12.00] <00:12.00>Hel<00:12.30>lo <00:12.60>world").first)
        XCTAssertEqual(line.text, "Hello world")
        let words = try XCTUnwrap(line.words)
        XCTAssertEqual(words.map(\.text), ["Hel", "lo ", "world"])
        XCTAssertEqual(words.map(\.offset), [0, 0.3, 0.6].map { $0 }, accuracy: 0.001)
    }

    func testEmptyLinesAreDropped() {
        XCTAssertTrue(LRCParser.parse("[00:01.00]\n[00:02.00]   ").isEmpty)
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
