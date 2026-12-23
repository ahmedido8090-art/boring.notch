//
//  MusicManager+Toast.swift
//  boringNotch
//
//  The song-change toast and the music sneak peek.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
extension MusicManager {
    /// The song-change toast: album art drops out of the notch with the
    /// title, then folds back. Waits a beat so artwork and its colour have
    /// settled, and only fires for an actual new track (not pause/resume).
    func showTrackToast() {
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled, self.isPlaying, !self.songTitle.isEmpty else { return }
            let key = "\(self.songTitle)|\(self.artistName)|\(self.bundleIdentifier ?? "")"
            guard key != self.lastToastKey else { return }
            self.lastToastKey = key
            NotchFeedback.post(.trackChange)
            guard NotchControl.currentViewModel()?.notchState != .open else { return }
            let hasArt = !self.usingAppIconForArtwork && self.albumArt !== defaultImage
            let banner = CustomBanner(
                kind: .track,
                title: self.songTitle,
                subtitle: self.artistName.isEmpty ? nil : self.artistName,
                symbol: "music.note",
                artwork: hasArt ? self.albumArt : nil,
                accent: self.vibrantColor ?? (hasArt ? self.avgColor : nil)
            )
            var drop = NotchBanner(
                id: "track-toast",
                content: .custom(banner),
                priority: .low,
                duration: Defaults[.trackChangeToastDuration],
                requeueIfPreempted: false
            )
            drop.silent = true
            NotchBannerCenter.shared.submit(drop)
        }
    }

    func updateSneakPeek() {
        guard isPlaying else { return }
        if Defaults[.trackChangeToast] {
            showTrackToast()
            return
        }
        guard Defaults[.enableSneakPeek] else { return }
        if Defaults[.sneakPeekStyles] == .standard {
            NotchUIEventBus.events.send(.sneakPeek(type: .music, value: 0))
        } else {
            NotchUIEventBus.events.send(.expandingView(type: .music))
        }
    }
}
