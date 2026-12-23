//
//  MusicManager+Artwork.swift
//  boringNotch
//
//  Album art, its colours and the idle state that follows playback.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
extension MusicManager {
    func triggerFlipAnimation() {
        // Cancel any existing animation
        flipWorkItem?.cancel()

        // Create a new animation
        let workItem = DispatchWorkItem { [weak self] in
            self?.isFlipping = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self?.isFlipping = false
            }
        }

        flipWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    func updateArtwork(_ artworkData: Data) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            if let artworkImage = NSImage(data: artworkData) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.artworkData == artworkData else { return }
                    self.usingAppIconForArtwork = false
                    self.updateAlbumArt(newAlbumArt: artworkImage)
                }
            }
        }
    }

    func updateIdleState(state: Bool) {
        if state {
            isPlayerIdle = false
            debounceIdleTask?.cancel()
        } else {
            debounceIdleTask?.cancel()
            debounceIdleTask = Task { [weak self] in
                guard let self = self else { return }
                try? await Task.sleep(for: .seconds(Defaults[.waitInterval]))
                withAnimation {
                    self.isPlayerIdle = !self.isPlaying
                }
            }
        }
    }


    func updateAlbumArt(newAlbumArt: NSImage) {
        workItem?.cancel()
        averageColorTask?.cancel()
        withAnimation(.smooth) {
            self.albumArt = newAlbumArt
            if Defaults[.coloredSpectrogram] {
                self.calculateAverageColor()
            }
        }
    }


    func calculateAverageColor() {
        let artwork = albumArt
        averageColorTask = Task { [weak self, artwork] in
            let color = await artwork.averageColor()
            let vibrant = await artwork.vibrantColors()
            let profile = await Task.detached(priority: .utility) { ArtworkAnalyzer.analyze(artwork) }.value
            let soft = await Task.detached(priority: .utility) { ArtworkAnalyzer.softImage(artwork) }.value
            guard !Task.isCancelled,
                  let self,
                  self.albumArt === artwork else {
                return
            }

            withAnimation(.smooth) {
                self.avgColor = color ?? .white
                self.vibrantColor = vibrant?.primary
                self.vibrantSecondaryColor = vibrant?.secondary
                self.artworkProfile = artwork === defaultImage ? nil : profile
                self.artworkSoft = artwork === defaultImage ? nil : soft
            }
        }
    }
}
