//
//  SettingsSearchTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class SettingsSearchTests: XCTestCase {
    func testRanking() {
        let titlePrefix = SettingsSearch.score(query: "clip", title: "Clipboard history", summary: "")
        let wordPrefix = SettingsSearch.score(query: "history", title: "Clipboard history", summary: "")
        let keyword = SettingsSearch.score(query: "paste", title: "Clipboard history", summary: "", keywords: ["paste"])
        let summaryOnly = SettingsSearch.score(query: "search", title: "Clipboard history", summary: "Search and pin")
        XCTAssertEqual([titlePrefix, wordPrefix, keyword, summaryOnly].compactMap { $0 }.count, 4)
        XCTAssertGreaterThan(titlePrefix!, wordPrefix!)
        XCTAssertGreaterThan(wordPrefix!, keyword!)
        XCTAssertGreaterThan(keyword!, summaryOnly!)
    }

    func testEveryWordMustMatch() {
        XCTAssertNotNil(SettingsSearch.score(query: "clipboard pin", title: "Clipboard history", summary: "pin things"))
        XCTAssertNil(SettingsSearch.score(query: "clipboard banana", title: "Clipboard history", summary: "pin things"))
        XCTAssertNil(SettingsSearch.score(query: "   ", title: "Anything"))
    }

    func testAccentsAndCase() {
        XCTAssertNotNil(SettingsSearch.score(query: "COLOUR", title: "Accent colour"))
        XCTAssertNotNil(SettingsSearch.score(query: "cafe", title: "Café mode"))
    }

    func testCatalogFindsNewFeatures() {
        XCTAssertEqual(FeatureCatalog.search("siri").first?.id, "intents")
        XCTAssertEqual(FeatureCatalog.search("airpods battery").first?.id, "devices")
        XCTAssertTrue(FeatureCatalog.search("zzzzqq").isEmpty)
        XCTAssertFalse(FeatureCatalog.whatsNew.isEmpty)
        XCTAssertEqual(Set(FeatureCatalog.features.map(\.id)).count, FeatureCatalog.features.count, "ids must be unique")
    }
}
