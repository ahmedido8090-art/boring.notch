import XCTest
@testable import boringNotch

final class LyricsEngineTests: XCTestCase {
    func testOffsetTagShiftsEveryLine() {
        let lrc = "[offset:+500]\n[00:10.00] first\n[00:20.00] second"
        let lines = LRCParser.parse(lrc)
        XCTAssertEqual(lines.map(\.text), ["first", "second"])
        XCTAssertEqual(lines[0].time, 9.5, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 19.5, accuracy: 0.001)
    }

    func testNegativeOffsetAndNeverBelowZero() {
        let lines = LRCParser.parse("[offset:-1000]\n[00:00.20] a\n[00:05.00] b")
        XCTAssertEqual(lines[0].time, 1.2, accuracy: 0.001)
        XCTAssertEqual(LRCParser.parse("[offset:+5000]\n[00:01.00] a")[0].time, 0, accuracy: 0.001)
    }

    func testNoOffsetTagLeavesTimesAlone() {
        XCTAssertEqual(LRCParser.parse("[00:10.00] a")[0].time, 10, accuracy: 0.001)
    }

    func testTitleOnlySearchNeedsTheSameArtistOrLength() {
        let hits: [[String: Any]] = [
            ["trackName": "Intro", "artistName": "Someone Else", "duration": 120.0],
            ["trackName": "Intro", "artistName": "The xx", "duration": 127.0],
            ["trackName": "Intro (Live)", "artistName": "Other", "duration": 128.0],
        ]
        let kept = LyricsMatcher.plausible(hits, title: "Intro", artist: "The xx", duration: 128, titleOnlySearch: true)
        XCTAssertEqual(kept.compactMap { $0["artistName"] as? String }, ["The xx", "Other"])
    }

    func testUnrelatedTitlesAreDroppedEvenWithArtistSearch() {
        let hits: [[String: Any]] = [
            ["trackName": "Completely Different", "artistName": "A", "duration": 200.0],
            ["trackName": "Hello", "artistName": "A", "duration": 200.0],
        ]
        XCTAssertEqual(LyricsMatcher.plausible(hits, title: "Hello", artist: "A", duration: 200, titleOnlySearch: false).count, 1)
    }

    func testUnknownArtistKeepsTitleMatches() {
        let hits: [[String: Any]] = [["trackName": "Hello", "artistName": "X", "duration": 1.0]]
        XCTAssertEqual(LyricsMatcher.plausible(hits, title: "Hello", artist: "", duration: 0, titleOnlySearch: true).count, 1)
    }
}
