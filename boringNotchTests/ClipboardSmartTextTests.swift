//
//  ClipboardSmartTextTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class ClipboardSmartTextTests: XCTestCase {
    func testDetectsTypes() {
        XCTAssertEqual(ClipSmartType.detect("https://example.com/a?b=1"), .url)
        XCTAssertEqual(ClipSmartType.detect("www.apple.com"), .url)
        XCTAssertEqual(ClipSmartType.detect("#ff8800"), .color)
        XCTAssertEqual(ClipSmartType.detect("rgb(10, 20, 30)"), .color)
        XCTAssertEqual(ClipSmartType.detect("someone@example.com"), .email)
        XCTAssertEqual(ClipSmartType.detect("+420 777 123 456"), .phone)
        XCTAssertEqual(ClipSmartType.detect("{\"a\": [1, 2]}"), .json)
        XCTAssertEqual(ClipSmartType.detect("hello world"), .plain)
        XCTAssertEqual(ClipSmartType.detect("not a url but has spaces.com"), .plain)
        XCTAssertEqual(ClipSmartType.detect("func a() {\n  return 1;\n}\nlet x = 2"), .code)
    }

    func testCleanURLRemovesTrackingOnly() {
        XCTAssertEqual(
            ClipSmartText.cleanURL("https://example.com/p?id=7&utm_source=x&fbclid=abc&utm_medium=y"),
            "https://example.com/p?id=7")
        XCTAssertEqual(ClipSmartText.cleanURL("https://youtu.be/xyz?si=tracking&t=30"), "https://youtu.be/xyz?t=30")
        XCTAssertEqual(ClipSmartText.cleanURL("https://example.com/p?si=keep"), "https://example.com/p?si=keep")
        XCTAssertNil(ClipTransform.cleanURL.apply(to: "https://example.com/clean"))
    }

    func testJSONReformat() {
        let minified = ClipSmartText.reformatJSON("{\n  \"b\": 1,\n  \"a\": 2\n}", pretty: false)
        XCTAssertEqual(minified, "{\"a\":2,\"b\":1}")
        XCTAssertNil(ClipSmartText.reformatJSON("{oops", pretty: true))
    }

    func testColorParsing() throws {
        let color = try XCTUnwrap(ClipSmartText.color(from: "#f80"))
        XCTAssertEqual(color.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(color.greenComponent, 0x88 / 255, accuracy: 0.01)
        XCTAssertNil(ClipSmartText.color(from: "#12"))
        XCTAssertNil(ClipSmartText.color(from: "rgb(999,0,0)"))
    }

    func testTransforms() {
        XCTAssertEqual(ClipTransform.stripFormatting.apply(to: "  a  \n   b "), "a\nb")
        XCTAssertEqual(ClipTransform.uppercase.apply(to: "ab"), "AB")
        XCTAssertNil(ClipTransform.uppercase.apply(to: "AB"))
    }

    func testSearchMatching() {
        XCTAssertTrue(ClipSmartText.matches("cafe", in: ["Café menu", nil]))
        XCTAssertTrue(ClipSmartText.matches("", in: [nil]))
        XCTAssertFalse(ClipSmartText.matches("zzz", in: ["abc", "def"]))
    }
}
