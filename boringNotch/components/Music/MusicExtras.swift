//
//  MusicExtras.swift
//  boringNotch
//
//  Two extra transport-row buttons:
//  • Sleep timer: pause after N minutes or when the current song ends, with a
//    gentle volume fade for the last seconds where the player allows it.
//  • Up Next: the songs queued after the current one (Apple Music only;
//    Spotify does not expose its queue to other apps).
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class MusicSleepTimer: ObservableObject {
    static let shared = MusicSleepTimer()

    @Published private(set) var endsAt: Date?
    @Published private(set) var endOfSong = false
    var isArmed: Bool { endsAt != nil || endOfSong }

    private var ticker: Timer?
    private var songKey = ""
    private var originalVolume: Double?
    private let fadeSeconds: TimeInterval = 12

    func start(minutes: Int) {
        cancel()
        endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        arm()
    }

    func startEndOfSong() {
        cancel()
        endOfSong = true
        songKey = Self.key()
        arm()
    }

    func cancel() {
        ticker?.invalidate(); ticker = nil
        endsAt = nil; endOfSong = false
        restoreVolume()
    }

    private static func key() -> String {
        let m = MusicManager.shared
        return "\(m.songTitle)|\(m.artistName)"
    }

    private func arm() {
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        let music = MusicManager.shared
        if endOfSong {
            // Pause as the song rolls over (the next one has barely started).
            if Self.key() != songKey { fire() }
            return
        }
        guard let end = endsAt else { return }
        let left = end.timeIntervalSinceNow
        if left <= 0 { fire(); return }
        if left <= fadeSeconds, music.volumeControlSupported, music.isPlaying {
            if originalVolume == nil { originalVolume = music.volume }
            music.setVolume(to: max(0, (originalVolume ?? 0.5) * left / fadeSeconds))
        }
    }

    private func fire() {
        MusicManager.shared.pause()
        let wasFading = originalVolume != nil
        ticker?.invalidate(); ticker = nil
        endsAt = nil; endOfSong = false
        if wasFading {
            // Bring the volume back once the player has actually stopped.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                restoreVolume()
            }
        }
        NotificationCenter.default.post(name: .buddyReact, object: nil, userInfo: ["kind": "clipboard"])
    }

    private func restoreVolume() {
        if let v = originalVolume { MusicManager.shared.setVolume(to: v) }
        originalVolume = nil
    }

    func label() -> String {
        if endOfSong { return String(localized: "End of song") }
        guard let end = endsAt else { return "" }
        let s = max(0, Int(end.timeIntervalSinceNow))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Queue

struct QueueTrack: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let artist: String
}

@MainActor
final class MusicQueue: ObservableObject {
    static let shared = MusicQueue()
    @Published private(set) var tracks: [QueueTrack] = []
    @Published private(set) var supported = true
    @Published private(set) var loading = false

    func refresh() {
        let bundle = MusicManager.shared.bundleIdentifier
        guard bundle == MediaAppBundleID.appleMusic else {
            supported = false; tracks = []; return
        }
        supported = true
        loading = true
        Task { @MainActor in
            defer { loading = false }
            let script = """
            tell application "Music"
                try
                    set pl to current playlist
                    set idx to index of current track
                    set n to count of tracks of pl
                    set out to ""
                    repeat with i from (idx + 1) to (idx + 15)
                        if i > n then exit repeat
                        set t to track i of pl
                        set out to out & (name of t) & "\t" & (artist of t) & "\n"
                    end repeat
                    return out
                on error
                    return ""
                end try
            end tell
            """
            let text = (try? await AppleScriptHelper.execute(script))?.stringValue ?? ""
            tracks = text.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                guard let title = parts.first, !title.isEmpty else { return nil }
                return QueueTrack(title: title, artist: parts.count > 1 ? parts[1] : "")
            }
        }
    }
}

// MARK: - Buttons

struct SleepTimerSlotButton: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var timer = MusicSleepTimer.shared
    @State private var showing = false

    var body: some View {
        HoverButton(icon: timer.isArmed ? "moon.zzz.fill" : "moon.zzz", iconColor: timer.isArmed ? .indigo : .primary, scale: .medium) {
            showing.toggle()
        }
        .overlay(alignment: .bottom) {
            if timer.isArmed {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(timer.label()).font(.system(size: 8, weight: .bold, design: .rounded)).foregroundStyle(.indigo)
                }
                .offset(y: 6)
            }
        }
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pause music in…").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
                ForEach([15, 30, 45, 60], id: \.self) { m in
                    row("\(m) minutes") { timer.start(minutes: m) }
                }
                row("End of this song") { timer.startEndOfSong() }
                if timer.isArmed {
                    Divider().padding(.vertical, 2)
                    row("Cancel timer", tint: .red) { timer.cancel() }
                }
            }
            .padding(12).frame(width: 170)
        }
        .onChange(of: showing) { _, v in vm.isPopoverActive = v }
        .onDisappear { vm.isPopoverActive = false }
    }

    private func row(_ title: LocalizedStringKey, tint: Color = .primary, _ action: @escaping () -> Void) -> some View {
        Button { action(); showing = false } label: {
            Text(title).font(.system(size: 12)).foregroundStyle(tint)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct QueueSlotButton: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var queue = MusicQueue.shared
    @State private var showing = false

    var body: some View {
        HoverButton(icon: "list.bullet", scale: .medium) {
            queue.refresh()
            showing.toggle()
        }
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Up next").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if !queue.supported {
                    Text("This player doesn't share its queue.\nIt works with Apple Music.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 6)
                } else if queue.tracks.isEmpty {
                    Text(queue.loading ? "Loading…" : "Nothing queued after this song.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 6)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(queue.tracks.enumerated()), id: \.element.id) { i, t in
                                HStack(spacing: 8) {
                                    Text("\(i + 1)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.tertiary).frame(width: 14)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(t.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                        if !t.artist.isEmpty { Text(t.artist).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 150)
                }
            }
            .padding(12).frame(width: 230)
        }
        .onChange(of: showing) { _, v in vm.isPopoverActive = v }
        .onDisappear { vm.isPopoverActive = false }
    }
}
