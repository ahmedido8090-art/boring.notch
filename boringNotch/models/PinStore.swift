//
//  PinStore.swift
//  boringNotch
//
//  Anything can be pinned: a shelf file, a downloaded file, a clipboard entry,
//  a link, a track. Pins survive restarts and sit at the top of search.
//

import Defaults
import Foundation

struct PinnedItem: Codable, Equatable, Identifiable, Defaults.Serializable {
    enum Kind: String, Codable { case file, text, link, track }

    /// Stable per thing, so pinning the same thing twice is a toggle: "file:/path", "text:hash".
    var id: String
    var kind: Kind
    var title: String
    var detail: String?
    /// The path, text, URL or "Artist – Title" the pin stands for.
    var payload: String
    /// A security-scoped bookmark, for files outside the app's own access.
    var bookmark: Data?
    var date: Date
    /// Optional group label, e.g. "Work".
    var group: String?

    var symbol: String {
        switch kind {
        case .file: "doc"
        case .text: "text.alignleft"
        case .link: "link"
        case .track: "music.note"
        }
    }

    var resolvedFileURL: URL? {
        guard kind == .file else { return nil }
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        return URL(fileURLWithPath: payload)
    }
}

enum PinStore {
    static let limit = 60

    static func file(_ url: URL, group: String? = nil) -> PinnedItem {
        PinnedItem(id: "file:" + url.standardizedFileURL.path, kind: .file, title: url.lastPathComponent,
                   detail: url.deletingLastPathComponent().path, payload: url.path,
                   bookmark: try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil),
                   date: Date(), group: group)
    }

    static func text(_ string: String, group: String? = nil) -> PinnedItem {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        return PinnedItem(id: "text:" + String(trimmed.hashValue), kind: .text, title: String(firstLine.prefix(80)),
                          detail: nil, payload: trimmed, bookmark: nil, date: Date(), group: group)
    }

    static func link(_ url: URL, title: String? = nil, group: String? = nil) -> PinnedItem {
        PinnedItem(id: "link:" + url.absoluteString, kind: .link, title: title ?? url.host ?? url.absoluteString,
                   detail: url.absoluteString, payload: url.absoluteString, bookmark: nil, date: Date(), group: group)
    }

    static func track(title: String, artist: String) -> PinnedItem {
        let label = artist.isEmpty ? title : "\(artist) – \(title)"
        return PinnedItem(id: "track:" + label.lowercased(), kind: .track, title: title, detail: artist.isEmpty ? nil : artist,
                          payload: label, bookmark: nil, date: Date(), group: nil)
    }

    static func isPinned(_ id: String, in pins: [PinnedItem]) -> Bool { pins.contains { $0.id == id } }

    /// Pins the item, or unpins it if it already is. Newest first, capped.
    static func toggled(_ item: PinnedItem, in pins: [PinnedItem]) -> [PinnedItem] {
        if isPinned(item.id, in: pins) { return pins.filter { $0.id != item.id } }
        return Array(([item] + pins).prefix(limit))
    }

    static func regrouped(_ pins: [PinnedItem], id: String, group: String?) -> [PinnedItem] {
        pins.map { pin in
            guard pin.id == id else { return pin }
            var copy = pin
            copy.group = (group?.isEmpty == false) ? group : nil
            return copy
        }
    }

    /// Drops file pins whose file is gone, so the strip never offers something that cannot open.
    static func pruned(_ pins: [PinnedItem], fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [PinnedItem] {
        pins.filter { pin in
            guard pin.kind == .file, let url = pin.resolvedFileURL else { return true }
            return fileExists(url)
        }
    }

    @MainActor static func toggle(_ item: PinnedItem) {
        let pins = Defaults[.pinnedItems]
        if !isPinned(item.id, in: pins) { NotchFeedback.post(.pin) }
        Defaults[.pinnedItems] = toggled(item, in: pins)
    }

    @MainActor static func isPinned(_ id: String) -> Bool { isPinned(id, in: Defaults[.pinnedItems]) }
}

extension Defaults.Keys {
    static let pinnedItems = Key<[PinnedItem]>("pinnedItems", default: [])
}
