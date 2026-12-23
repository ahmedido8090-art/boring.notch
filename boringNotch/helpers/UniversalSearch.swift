//
//  UniversalSearch.swift
//  boringNotch
//
//  One query across everything the notch keeps: pins, the shelf, the clipboard,
//  recent downloads and cached lyrics. Prefixes narrow it down:
//    >  run a command        @shelf  @clip  @downloads  @lyrics  @pins  limit to a source
//    #  pinned things only
//  Pure where it can be, so the parsing and ranking are tested.
//

import Foundation

enum SearchSource: String, CaseIterable, Identifiable {
    case pins, shelf, clipboard, downloads, lyrics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pins: String(localized: "Pinned")
        case .shelf: String(localized: "Shelf")
        case .clipboard: String(localized: "Clipboard")
        case .downloads: String(localized: "Downloads")
        case .lyrics: String(localized: "Lyrics")
        }
    }

    var symbol: String {
        switch self {
        case .pins: "pin.fill"
        case .shelf: "tray"
        case .clipboard: "list.clipboard"
        case .downloads: "arrow.down.circle"
        case .lyrics: "text.quote"
        }
    }

    /// The word typed after @.
    static func from(handle: String) -> SearchSource? {
        switch handle.lowercased() {
        case "pin", "pins", "pinned": .pins
        case "shelf": .shelf
        case "clip", "clipboard", "copied": .clipboard
        case "download", "downloads", "dl": .downloads
        case "lyric", "lyrics": .lyrics
        default: nil
        }
    }
}

struct SearchQuery: Equatable {
    var text = ""
    var source: SearchSource?
    var pinnedOnly = false
    var isCommand = false

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty && source == nil && !pinnedOnly && !isCommand }

    static func parse(_ raw: String) -> SearchQuery {
        var rest = raw.trimmingCharacters(in: .whitespaces)
        var query = SearchQuery()
        if rest.hasPrefix(">") {
            query.isCommand = true
            query.text = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
            return query
        }
        if rest.hasPrefix("#") {
            query.pinnedOnly = true
            rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if rest.hasPrefix("@") {
            let body = rest.dropFirst()
            let handle = body.prefix { !$0.isWhitespace }
            if let source = SearchSource.from(handle: String(handle)) {
                query.source = source
                rest = String(body.dropFirst(handle.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        query.text = rest
        return query
    }
}

struct SearchHit: Identifiable, Equatable {
    enum Action: Equatable {
        case copy(String)
        case open(URL)
        case reveal(URL)
        case showShelf
        case copyTrack(String)
        case pasteClip(UUID)
    }

    let id: String
    let source: SearchSource
    let title: String
    var detail: String?
    var symbol: String
    var pinned: Bool = false
    var pinID: String?
    var action: Action
    /// Words searched besides the title.
    var keywords: [String] = []
}

enum UniversalSearch {
    static let perSourceLimit = 6

    /// Filters and ranks hits for a query. Pins always come first among equals.
    static func results(for query: SearchQuery, in hits: [SearchHit]) -> [SearchHit] {
        var pool = hits
        if let source = query.source { pool = pool.filter { $0.source == source || ($0.pinned && source == .pins) } }
        if query.pinnedOnly || query.source == .pins { pool = pool.filter(\.pinned) }

        let text = query.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            // Nothing typed: show what is pinned, then what is newest, a few per source.
            return limited(pool.sorted { $0.pinned && !$1.pinned })
        }
        let ranked = SettingsSearch.rank(pool, query: text) { ($0.title, $0.detail ?? "", $0.keywords) }
        return limited(ranked.enumerated().sorted { lhs, rhs in
            if lhs.element.pinned != rhs.element.pinned { return lhs.element.pinned }
            return lhs.offset < rhs.offset
        }.map(\.element))
    }

    private static func limited(_ hits: [SearchHit]) -> [SearchHit] {
        var counts: [SearchSource: Int] = [:]
        return hits.filter { hit in
            counts[hit.source, default: 0] += 1
            return counts[hit.source]! <= perSourceLimit
        }
    }

    /// The line of lyrics that contains the query, for a result's subtitle.
    static func matchingLine(in lyrics: String, query: String) -> String? {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 2 else { return nil }
        return lyrics.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.lowercased().contains(needle) }
    }
}

// MARK: Commands

struct SearchCommand: Identifiable, Equatable {
    enum Kind: Equatable {
        case openSettings, openShelf, openTasks, openHome, openSearch, pinCurrentTrack, clearClipboard, exportSettings
        case qrFromClipboard, scanClipboardQR, sendClipboardToPhone, sendToPhone(String)
    }
    let kind: Kind
    let title: String
    let symbol: String
    var keywords: [String] = []
    /// Needs a second press.
    var destructive = false
    /// Only offered while this feature is switched on.
    var requires: FeatureFlag?
    var id: String { String(describing: kind) }

    static let all: [SearchCommand] = [
        .init(kind: .openSettings, title: String(localized: "Open Settings"), symbol: "gear", keywords: ["preferences", "options"]),
        .init(kind: .openHome, title: String(localized: "Go to Home"), symbol: "house", keywords: ["music", "player"]),
        .init(kind: .openShelf, title: String(localized: "Go to Shelf"), symbol: "tray", keywords: ["files", "clipboard", "downloads"]),
        .init(kind: .openTasks, title: String(localized: "Go to Tasks"), symbol: "checklist", keywords: ["todo", "reminders"]),
        .init(kind: .pinCurrentTrack, title: String(localized: "Pin the current track"), symbol: "pin", keywords: ["song", "music", "favourite"]),
        .init(kind: .exportSettings, title: String(localized: "Export settings…"), symbol: "square.and.arrow.up", keywords: ["backup"]),
        .init(kind: .qrFromClipboard, title: String(localized: "Make a QR code from the clipboard"), symbol: "qrcode", keywords: ["generate", "share", "link"], requires: .qrTools),
        .init(kind: .scanClipboardQR, title: String(localized: "Scan a QR code in the clipboard image"), symbol: "qrcode.viewfinder", keywords: ["read", "screenshot", "camera"], requires: .qrTools),
        .init(kind: .sendClipboardToPhone, title: String(localized: "Send the clipboard to my iPhone"), symbol: "paperplane", keywords: ["message", "imessage", "phone"], requires: .messageToSelf),
        .init(kind: .clearClipboard, title: String(localized: "Clear clipboard history"), symbol: "trash", keywords: ["wipe", "delete", "history"], destructive: true),
    ]

    /// The commands whose feature is on.
    static func available(flags isEnabled: (FeatureFlag) -> Bool = { $0.isEnabled }) -> [SearchCommand] {
        all.filter { $0.requires.map(isEnabled) ?? true }
    }

    static func matching(_ text: String, flags isEnabled: (FeatureFlag) -> Bool = { $0.isEnabled }) -> [SearchCommand] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let pool = available(flags: isEnabled)
        guard !trimmed.isEmpty else { return pool }
        return SettingsSearch.rank(pool, query: trimmed) { ($0.title, "", $0.keywords) }
    }

    /// "send lunch at 1" → a command that sends "lunch at 1" to your own iPhone.
    static func sendCommand(for text: String, flags isEnabled: (FeatureFlag) -> Bool = { $0.isEnabled }) -> SearchCommand? {
        guard isEnabled(.messageToSelf) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("send "), trimmed.count > 5 else { return nil }
        let body = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        return SearchCommand(kind: .sendToPhone(body), title: String(localized: "Send “\(String(body.prefix(40)))” to my iPhone"), symbol: "paperplane.fill", requires: .messageToSelf)
    }
}
