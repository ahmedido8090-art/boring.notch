//
//  LyricsDiskCache.swift
//  boringNotch
//
//  Remembers fetched lyrics between launches so a song you play often shows
//  its lyrics instantly and works offline. Lives in Caches: lyrics are cheap
//  to fetch again, so macOS may clear it whenever it needs the space.
//

import CryptoKit
import Foundation

struct CachedLyrics: Codable {
    var plain: String
    var lines: [LyricLine]
}

enum LyricsDiskCache {
    private static let maxFiles = 400

    private static var folder: URL? {
        guard let caches = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let url = caches.appendingPathComponent("BoringNotch/Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func file(for key: String) -> URL? {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder?.appendingPathComponent(hash + ".json")
    }

    static func load(key: String) -> CachedLyrics? {
        guard let url = file(for: key), let data = try? Data(contentsOf: url) else { return nil }
        // Touch it so the oldest-first pruning keeps what is actually played.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return try? JSONDecoder().decode(CachedLyrics.self, from: data)
    }

    static func save(_ lyrics: CachedLyrics, key: String) {
        guard let url = file(for: key), let data = try? JSONEncoder().encode(lyrics) else { return }
        try? data.write(to: url, options: .atomic)
        prune()
    }

    /// Cached songs whose words contain the query, newest first. Reads the cache folder, so call it off the main thread.
    nonisolated static func search(_ query: String, limit: Int = 6) -> [(line: String, modified: Date)] {
        guard query.trimmingCharacters(in: .whitespaces).count >= 3,
              let caches = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: false),
              let files = try? FileManager.default.contentsOfDirectory(
                at: caches.appendingPathComponent("BoringNotch/Lyrics", isDirectory: true),
                includingPropertiesForKeys: [.contentModificationDateKey])
        else { return [] }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        var found: [(String, Date)] = []
        for (url, date) in dated {
            guard let data = try? Data(contentsOf: url), let lyrics = try? JSONDecoder().decode(CachedLyrics.self, from: data),
                  let line = UniversalSearch.matchingLine(in: lyrics.plain, query: query) else { continue }
            found.append((line, date))
            if found.count >= limit { break }
        }
        return found
    }

    private static func prune() {
        guard let folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > maxFiles else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        for url in sorted.prefix(files.count - maxFiles) { try? FileManager.default.removeItem(at: url) }
    }
}
