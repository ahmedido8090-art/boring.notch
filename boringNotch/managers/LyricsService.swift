//
//  LyricsService.swift
//  boringNotch
//
//  Extracted from MusicManager for better separation of concerns.
//

import AppKit
import Foundation

/// Service responsible for fetching and parsing lyrics for the currently playing track.
@MainActor
final class LyricsService: ObservableObject {
    static let shared = LyricsService()

    @Published var currentLyrics: String = ""
    @Published var isFetchingLyrics: Bool = false
    @Published var syncedLyrics: [(time: Double, text: String)] = []
    /// Per-word timing for lines whose source carried it, keyed by the line's start time.
    @Published private(set) var lineWords: [Double: [WordTiming]] = [:]

    // Cache to avoid redundant fetches; NSCache evicts under memory pressure
    // instead of growing for the whole session.
    private final class LyricsEntry {
        let plain: String
        let lines: [LyricLine]
        init(plain: String, lines: [LyricLine]) {
            self.plain = plain
            self.lines = lines
        }
    }
    private let lyricsCache = NSCache<NSString, LyricsEntry>()
    private var currentFetchTask: Task<Void, Never>?
    /// Bumped for every new fetch or clear, so a slow fetch for an earlier track can't overwrite newer lyrics.
    private var fetchGeneration = 0
    /// Key of the track whose lyrics are shown or being fetched.
    private var activeKey: String?

    private init() {}

    // MARK: - Public API

    /// Fetches lyrics for the given track, preferring native Apple Music lyrics when available.
    /// `duration` (seconds, 0 if unknown) picks the right version of the song: lyric sites
    /// often list several cuts with different lengths, and the wrong one throws off the timing.
    func fetchLyrics(bundleIdentifier: String?, title: String, artist: String, duration: Double = 0) async {
        guard !title.isEmpty else {
            clearLyrics()
            return
        }

        let cacheKey = cacheKey(title: title, artist: artist)
        // The player re-announcing the same track must not restart the fetch (that flashed "Loading lyrics…").
        if cacheKey == activeKey, isFetchingLyrics || !currentLyrics.isEmpty { return }

        // Cancel any pending fetch
        currentFetchTask?.cancel()
        fetchGeneration += 1
        let generation = fetchGeneration
        activeKey = cacheKey

        // Check cache first
        if let cached = lyricsCache.object(forKey: cacheKey as NSString) {
            apply(plain: cached.plain, lines: cached.lines)
            isFetchingLyrics = false
            return
        }
        // Played before (maybe in an earlier session): no network needed.
        if let stored = LyricsDiskCache.load(key: cacheKey) {
            lyricsCache.setObject(LyricsEntry(plain: stored.plain, lines: stored.lines), forKey: cacheKey as NSString)
            apply(plain: stored.plain, lines: stored.lines)
            isFetchingLyrics = false
            return
        }

        isFetchingLyrics = true
        apply(plain: "", lines: [])

        let task = Task { [weak self] in
            guard let self = self else { return }

            // Try Apple Music first if applicable
            if let bundleIdentifier = bundleIdentifier, bundleIdentifier.contains(MediaAppBundleID.appleMusic) {
                if let lyrics = await self.fetchAppleMusicLyrics() {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.fetchGeneration == generation else { return }
                        self.apply(plain: lyrics, lines: [])
                        self.isFetchingLyrics = false
                        self.lyricsCache.setObject(LyricsEntry(plain: lyrics, lines: []), forKey: cacheKey as NSString)
                    }
                    return
                }
            }

            // Fallback to web
            guard !Task.isCancelled else { return }
            let webResult = await self.fetchLyricsFromWeb(title: title, artist: artist, duration: duration)

            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.fetchGeneration == generation else { return }
                self.apply(plain: webResult.plain, lines: webResult.lines)
                self.isFetchingLyrics = false
                if !webResult.plain.isEmpty {
                    self.lyricsCache.setObject(LyricsEntry(plain: webResult.plain, lines: webResult.lines), forKey: cacheKey as NSString)
                    LyricsDiskCache.save(CachedLyrics(plain: webResult.plain, lines: webResult.lines), key: cacheKey)
                }
            }
        }

        currentFetchTask = task
        await task.value
    }

    /// Fetches lyrics for a track into the disk cache without touching what is on screen.
    /// Returns true when the track ends up cached (it already was, or it was just found).
    func prefetch(title: String, artist: String, duration: Double) async -> Bool {
        let key = cacheKey(title: title, artist: artist)
        if lyricsCache.object(forKey: key as NSString) != nil || LyricsDiskCache.load(key: key) != nil { return true }
        let result = await fetchLyricsFromWeb(title: title, artist: artist, duration: duration)
        guard !result.plain.isEmpty else { return false }
        lyricsCache.setObject(LyricsEntry(plain: result.plain, lines: result.lines), forKey: key as NSString)
        LyricsDiskCache.save(CachedLyrics(plain: result.plain, lines: result.lines), key: key)
        return true
    }

    /// Clears all lyrics data.
    func clearLyrics() {
        currentFetchTask?.cancel()
        currentFetchTask = nil
        fetchGeneration += 1
        activeKey = nil
        apply(plain: "", lines: [])
        isFetchingLyrics = false
    }

    private func apply(plain: String, lines: [LyricLine]) {
        currentLyrics = plain
        syncedLyrics = lines.map { ($0.time, $0.text) }
        lineWords = Dictionary(lines.compactMap { line in line.words.map { (line.time, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    /// Returns the lyric line at the given elapsed time for synced lyrics.
    func lyricLine(at elapsed: Double) -> String {
        lyricLineContext(at: elapsed).text
    }

    /// Returns the active synced lyric line and its timing window.
    func lyricLineContext(at elapsed: Double) -> (text: String, startTime: Double, endTime: Double?) {
        guard !syncedLyrics.isEmpty else { return (currentLyrics, 0, nil) }

        // Binary search for last line with time <= elapsed
        var low = 0
        var high = syncedLyrics.count - 1
        var idx = 0
        while low <= high {
            let mid = (low + high) / 2
            if syncedLyrics[mid].time <= elapsed {
                idx = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let nextIndex = syncedLyrics.index(after: idx)
        let endTime = nextIndex < syncedLyrics.endIndex ? syncedLyrics[nextIndex].time : nil
        return (syncedLyrics[idx].text, syncedLyrics[idx].time, endTime)
    }

    // MARK: - Private Methods

    private func cacheKey(title: String, artist: String) -> String {
        "\(normalizedQuery(title))|\(normalizedQuery(artist))"
    }

    private func fetchAppleMusicLyrics() async -> String? {
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
        guard !runningApps.isEmpty else { return nil }

        let script = """
        tell application "Music"
            if it is running then
                if player state is playing or player state is paused then
                    try
                        set l to lyrics of current track
                        if l is missing value then
                            return ""
                        else
                            return l
                        end if
                    on error
                        return ""
                    end try
                else
                    return ""
                end if
            else
                return ""
            end if
        end tell
        """

        do {
            if let result = try await AppleScriptHelper.execute(script),
               let lyricsString = result.stringValue,
               !lyricsString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return lyricsString.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } catch {
            // Fall through to return nil
        }
        return nil
    }

    private func fetchLyricsFromWeb(title: String, artist: String, duration: Double) async -> (plain: String, lines: [LyricLine]) {
        let cleanTitle = normalizedQuery(title)
        let cleanArtist = normalizedQuery(artist)

        guard let encodedTitle = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return ("", [])
        }

        // Try with artist first, then without if no results
        let searchStrategies: [(url: String, titleOnly: Bool)] = {
            var strategies: [(String, Bool)] = []

            // Strategy 1: Search with artist (if provided)
            if !cleanArtist.isEmpty,
               let encodedArtist = cleanArtist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                strategies.append(("https://lrclib.net/api/search?track_name=\(encodedTitle)&artist_name=\(encodedArtist)", false))
            }

            // Strategy 2: Search with title only (always include as fallback)
            strategies.append(("https://lrclib.net/api/search?track_name=\(encodedTitle)", true))

            return strategies
        }()

        for (urlString, titleOnly) in searchStrategies {
            guard let url = URL(string: urlString) else { continue }

            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 10

                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    continue
                }

                if let jsonArray = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                   let first = findBestMatch(
                    in: LyricsMatcher.plausible(jsonArray, title: cleanTitle, artist: cleanArtist, duration: duration, titleOnlySearch: titleOnly),
                    title: cleanTitle, artist: cleanArtist, duration: duration) {
                    let plain = (first["plainLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let synced = (first["syncedLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    if !plain.isEmpty || !synced.isEmpty {
                        let resolvedPlain = plain.isEmpty ? synced : plain
                        let parsedSynced = synced.isEmpty ? [] : LRCParser.parse(synced)
                        return (resolvedPlain, parsedSynced)
                    }
                }
            } catch {
                continue
            }
        }

        return ("", [])
    }

    /// Find the best matching result from the search results based on title similarity
    private func findBestMatch(in results: [[String: Any]], title: String, artist: String, duration: Double) -> [String: Any]? {
        guard !results.isEmpty else { return nil }

        // If only one result, use it
        if results.count == 1 { return results.first }

        let normalizedTitle = title.lowercased()
        let normalizedArtist = artist.lowercased()

        // Score each result and pick the best
        var bestResult: [String: Any]?
        var bestScore = Int.min
        var bestDurationDiff = Double.infinity

        for result in results {
            var score = 0

            // Check title match
            if let resultTitle = result["trackName"] as? String {
                if resultTitle.lowercased() == normalizedTitle {
                    score += 10
                } else if resultTitle.lowercased().contains(normalizedTitle) || normalizedTitle.contains(resultTitle.lowercased()) {
                    score += 5
                }
            }

            // Check artist match (bonus if provided and matches)
            if !normalizedArtist.isEmpty, let resultArtist = result["artistName"] as? String {
                if resultArtist.lowercased() == normalizedArtist {
                    score += 8
                } else if resultArtist.lowercased().contains(normalizedArtist) || normalizedArtist.contains(resultArtist.lowercased()) {
                    score += 4
                }
            }

            // Prefer results with lyrics
            if let plain = result["plainLyrics"] as? String, !plain.isEmpty {
                score += 2
            }
            if let synced = result["syncedLyrics"] as? String, !synced.isEmpty {
                score += 3
            }

            // Matching length beats everything except title/artist: a different cut of the
            // song (extended, radio edit, live) has its lines at different times.
            var durationDiff = Double.infinity
            if duration > 0, let resultDuration = result["duration"] as? Double, resultDuration > 0 {
                durationDiff = abs(resultDuration - duration)
                if durationDiff <= 3 {
                    score += 12
                } else if durationDiff <= 8 {
                    score += 6
                } else if durationDiff > 15 {
                    score -= 10
                }
            }

            if score > bestScore || (score == bestScore && durationDiff < bestDurationDiff) {
                bestScore = score
                bestResult = result
                bestDurationDiff = durationDiff
            }
        }

        return bestResult ?? results.first
    }

    private func normalizedQuery(_ string: String) -> String {
        string
            .folding(options: .diacriticInsensitive, locale: .current)
            .replacingOccurrences(of: "\u{FFFD}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


/// Drops search hits that are almost certainly a different song, so wrong lyrics are never shown
/// (showing none is better than lyrics of another track).
enum LyricsMatcher {
    static func plausible(_ results: [[String: Any]], title: String, artist: String, duration: Double, titleOnlySearch: Bool) -> [[String: Any]] {
        let wantedTitle = title.lowercased()
        let wantedArtist = artist.lowercased()
        return results.filter { result in
            let resultTitle = (result["trackName"] as? String ?? "").lowercased()
            guard resultTitle == wantedTitle || resultTitle.contains(wantedTitle) || wantedTitle.contains(resultTitle), !resultTitle.isEmpty else { return false }
            // A title-only search returns every song with that name: with a known artist, the hit has to be
            // by that artist, or at least the same length as the playing track.
            if titleOnlySearch, !wantedArtist.isEmpty {
                let resultArtist = (result["artistName"] as? String ?? "").lowercased()
                let sameArtist = !resultArtist.isEmpty && (resultArtist == wantedArtist || resultArtist.contains(wantedArtist) || wantedArtist.contains(resultArtist))
                let resultDuration = result["duration"] as? Double ?? 0
                let sameLength = duration > 0 && resultDuration > 0 && abs(resultDuration - duration) <= 3
                return sameArtist || sameLength
            }
            return true
        }
    }
}
