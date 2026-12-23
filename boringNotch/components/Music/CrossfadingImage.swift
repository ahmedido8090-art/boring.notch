//
//  CrossfadingImage.swift
//  boringNotch
//
//  Shows an image and, when it changes, dissolves from the old one to the new one
//  with a slight settle, instead of a hard swap. Keeps one view identity, so
//  matched-geometry animations on the container still work.
//

import AppKit
import SwiftUI

struct CrossfadingImage: View {
    let image: NSImage
    var duration: Double = 0.5
    var enabled = true

    @State private var current: NSImage
    @State private var previous: NSImage?
    @State private var progress: Double = 1

    init(image: NSImage, duration: Double = 0.5, enabled: Bool = true) {
        self.image = image
        self.duration = duration
        self.enabled = enabled
        _current = State(initialValue: image)
    }

    var body: some View {
        ZStack {
            if let previous {
                Image(nsImage: previous)
                    .interpolation(.high).resizable().scaledToFit()
                    .opacity(1 - progress)
                    .scaleEffect(1 + 0.04 * progress)
            }
            Image(nsImage: current)
                .interpolation(.high).resizable().scaledToFit()
                .opacity(previous == nil ? 1 : progress)
                .scaleEffect(previous == nil ? 1 : 0.96 + 0.04 * progress)
        }
        .onChange(of: image) { _, new in
            guard enabled, !NotchAccessibility.reduceMotion else {
                current = new
                previous = nil
                progress = 1
                return
            }
            previous = current
            current = new
            progress = 0
            withAnimation(.easeInOut(duration: duration)) { progress = 1 }
            Task {
                try? await Task.sleep(for: .seconds(duration + 0.05))
                previous = nil
            }
        }
    }
}
