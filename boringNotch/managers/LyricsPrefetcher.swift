//
//  LyricsPrefetcher.swift
//  boringNotch
//
//  Downloads lyrics ahead of time for the tracks in your Apple Music library, so they
//  show instantly and without a network. Runs politely (about one request a second),
//  can be cancelled, and skips anything already cached. Apple Music is the only source
//  that can list a whole library to the notch; other players' lyrics are cached as they play.
//

import Defaults
import Foundation

struct LibraryTrack: Equatable {
    var title: String
    var artist: String
    var duration: Double
}

enum LibraryTrackList {
    /// Parses the script's "title\u{1F}artist\u{1F}seconds" lines. Pure.
    static func parse(_ lines: [String]) -> [LibraryTrack] {
        lines.compactMap { line in
            let parts = line.components(separatedBy: "\u{1F}")
            guard parts.count == 3, !parts[0].isEmpty else { return nil }
            return LibraryTrack(title: parts[0], artist: parts[1], duration: Double(parts[2]) ?? 0)
        }
    }

    /// Drops repeats of the same song so a track in five playlists is fetched once.
    static func unique(_ tracks: [LibraryTrack]) -> [LibraryTrack] {
        var seen = Set<String>()
        return tracks.filter { seen.insert(($0.title + "|" + $0.artist).lowercased()).inserted }
    }
}

@MainActor
final class LyricsPrefetcher: ObservableObject {
    static let shared = LyricsPrefetcher()

    enum State: Equatable {
        case idle
        case listing
        case running(done: Int, total: Int, found: Int)
        case finished(found: Int, total: Int)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private var task: Task<Void, Never>?
    static let libraryLimit = 500

    var isBusy: Bool {
        switch state {
        case .listing, .running: true
        default: false
        }
    }

    func start() {
        guard !isBusy else { return }
        state = .listing
        task = Task { [weak self] in
            guard let self else { return }
            let tracks: [LibraryTrack]
            do {
                tracks = LibraryTrackList.unique(try await Self.libraryTracks())
            } catch {
                state = .failed(String(localized: "Couldn't read your Music library. Allow Boring Notch to control Music in System Settings → Privacy & Security → Automation."))
                return
            }
            guard !tracks.isEmpty else { state = .failed(String(localized: "Your Music library is empty.")); return }
            var found = 0
            for (index, track) in tracks.enumerated() {
                if Task.isCancelled { state = .idle; return }
                state = .running(done: index, total: tracks.count, found: found)
                if await LyricsService.shared.prefetch(title: track.title, artist: track.artist, duration: track.duration) { found += 1 }
                // Be gentle with the lyrics service.
                try? await Task.sleep(for: .milliseconds(900))
            }
            state = .finished(found: found, total: tracks.count)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
    }

    private static func libraryTracks() async throws -> [LibraryTrack] {
        let script = """
        tell application "Music"
            set n to count of tracks of library playlist 1
            if n is 0 then return ""
            set upper to \(libraryLimit)
            if n < upper then set upper to n
            set theTracks to tracks 1 thru upper of library playlist 1
            set titles to name of theTracks
            set artists to artist of theTracks
            set lengths to duration of theTracks
            set out to {}
            repeat with i from 1 to upper
                set end of out to (item i of titles) & (character id 31) & (item i of artists) & (character id 31) & ((item i of lengths) as text)
            end repeat
            set AppleScript's text item delimiters to linefeed
            return out as text
        end tell
        """
        let result = try await AppleScriptHelper.execute(script)
        return LibraryTrackList.parse((result?.stringValue ?? "").components(separatedBy: "\n"))
    }
}
