//
//  SettingsSearch.swift
//  boringNotch
//
//  Ranks settings against what was typed. Pure, so it is easy to test.
//

import Foundation

enum SettingsSearch {
    /// nil = no match. Higher is better: a title that starts with the query beats a
    /// word that starts with it, which beats a plain substring, which beats a hit in
    /// the description or keywords. Every word typed has to match somewhere.
    static func score(query: String, title: String, summary: String = "", keywords: [String] = []) -> Int? {
        let words = normalize(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        let title = normalize(title)
        let summary = normalize(summary)
        let keywords = keywords.map(normalize)

        var total = 0
        for word in words {
            if title.hasPrefix(word) { total += 100 }
            else if title.split(separator: " ").contains(where: { $0.hasPrefix(word) }) { total += 70 }
            else if title.contains(word) { total += 50 }
            else if keywords.contains(where: { $0.hasPrefix(word) }) { total += 40 }
            else if keywords.contains(where: { $0.contains(word) }) { total += 25 }
            else if summary.contains(word) { total += 15 }
            else { return nil }
        }
        return total
    }

    static func rank<Item>(_ items: [Item], query: String, fields: (Item) -> (title: String, summary: String, keywords: [String])) -> [Item] {
        items.compactMap { item -> (Item, Int)? in
            let f = fields(item)
            return score(query: query, title: f.title, summary: f.summary, keywords: f.keywords).map { (item, $0) }
        }
        .enumerated()
        .sorted { ($0.element.1, -$0.offset) > ($1.element.1, -$1.offset) }
        .map(\.element.0)
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
