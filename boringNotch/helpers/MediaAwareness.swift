//
//  MediaAwareness.swift
//  boringNotch
//
//  Knows whether what is playing is music, a video or a podcast, so the player can
//  offer what suits it: skip back/forward instead of previous/next, and a "time left,
//  ends at 9:42" line. Players only report a title, artist, length and position, so
//  this is a judgement from the app and the length. It cannot know chapters or find
//  an intro to skip: browsers don't expose either to the system.
//

import Foundation

enum MediaKind: Equatable {
    case music, video, podcast

    var symbol: String {
        switch self {
        case .music: "music.note"
        case .video: "play.rectangle"
        case .podcast: "mic"
        }
    }
}

enum MediaAwareness {
    static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary",
        "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "org.chromium.Chromium",
    ]
    static let videoPlayers: Set<String> = [
        "org.videolan.vlc", "com.colliderli.iina", "com.apple.QuickTimePlayerX", "com.apple.TV", "tv.plex.desktop",
        "io.mpv", "com.firecore.infuse",
    ]
    static let podcastPlayers: Set<String> = [
        "com.apple.podcasts", "fm.overcast.overcast", "au.com.shiftyjelly.PocketCasts", "com.pocketcasts.macos",
        "com.castro.mac", "com.audible.mac",
    ]
    /// Music apps that also play podcasts and audiobooks: anything this long is almost never a song.
    static let mixedAudioApps: Set<String> = ["com.spotify.client", "com.apple.Music"]
    static let longFormSeconds: TimeInterval = 20 * 60

    static func classify(bundleID: String?, duration: TimeInterval) -> MediaKind {
        guard let bundleID else { return .music }
        if podcastPlayers.contains(bundleID) { return .podcast }
        if videoPlayers.contains(bundleID) || browsers.contains(bundleID) { return .video }
        if mixedAudioApps.contains(bundleID), duration >= longFormSeconds { return .podcast }
        return .music
    }

    /// Previous/next make little sense for a video or an episode, so they become skip back and forward.
    static func slots(_ configured: [MusicControlButton], kind: MediaKind) -> [MusicControlButton] {
        guard kind != .music else { return configured }
        return configured.map { slot in
            switch slot {
            case .previous: .goBackward
            case .next: .goForward
            default: slot
            }
        }
    }

    /// When it will finish if it plays on at the current speed. nil when the length or speed is unknown.
    static func finishTime(elapsed: TimeInterval, duration: TimeInterval, rate: Double, now: Date) -> Date? {
        guard duration > 0, rate > 0, elapsed < duration else { return nil }
        return now.addingTimeInterval((duration - elapsed) / rate)
    }

    /// "1:23:10" or "4:05".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "1:23:10 left · ends 9:42 PM". Empty for music, and when there is nothing to say.
    static func summary(kind: MediaKind, elapsed: TimeInterval, duration: TimeInterval, rate: Double, now: Date,
                        formatter: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> String {
        guard kind != .music, duration > 0, elapsed < duration else { return "" }
        let left = String(localized: "\(clock((duration - elapsed) / max(rate, 0.1))) left")
        guard let end = finishTime(elapsed: elapsed, duration: duration, rate: rate, now: now) else { return left }
        let speed = abs(rate - 1) > 0.01 ? " · " + String(format: "%g×", rate) : ""
        return left + " · " + String(localized: "ends \(formatter(end))") + speed
    }
}
