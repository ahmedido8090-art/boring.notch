//
//  NotchBarsVisualizer.swift
//  boringNotch
//
//  Thin spectrum bars shown just below the closed notch while audio plays.
//  The audio tap runs only while this view is in the hierarchy.
//

import Defaults
import SwiftUI

@available(macOS 14.2, *)
struct NotchBarsVisualizer: View {
    @ObservedObject var musicManager = MusicManager.shared
    @Default(.coloredSpectrogram) var coloredSpectrogram

    var maxHeight: CGFloat = 16

    private let barWidth: CGFloat = 3
    private let spacing: CGFloat = 2
    private let minHeight: CGFloat = 2

    private var barColor: Color {
        coloredSpectrogram ? Color(nsColor: musicManager.avgColor).opacity(0.95) : .white.opacity(0.9)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 40.0)) { timeline in
            Canvas { context, size in
                // Reading the date makes Canvas redraw on every tick instead of caching.
                _ = timeline.date
                // More notch width -> more bars; bar thickness stays constant.
                let count = max(1, Int((size.width + spacing) / (barWidth + spacing)))
                let used = CGFloat(count) * barWidth + CGFloat(count - 1) * spacing
                let originX = (size.width - used) / 2
                let raw = AudioTapManager.shared.levels()
                for index in 0..<count {
                    let level = Self.sample(raw, at: index, of: count)
                    let height = minHeight + (maxHeight - minHeight) * CGFloat(level)
                    // Anchored to the notch's bottom edge, growing downward.
                    let rect = CGRect(x: originX + CGFloat(index) * (barWidth + spacing), y: 0, width: barWidth, height: height)
                    let bar = UnevenRoundedRectangle(bottomLeadingRadius: barWidth / 2, bottomTrailingRadius: barWidth / 2)
                        .path(in: rect)
                    context.fill(bar, with: .color(barColor))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: maxHeight)
        .onAppear { AudioTapManager.shared.start() }
        .onDisappear { AudioTapManager.shared.stop() }
    }

    /// Linearly resamples the analysis bands to `count` bars, lightly smoothed across neighbours.
    private static func sample(_ levels: [Float], at index: Int, of count: Int) -> Float {
        guard levels.count > 1, count > 1 else { return levels.first ?? 0 }
        let position = Float(index) / Float(count - 1) * Float(levels.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, levels.count - 1)
        let fraction = position - Float(lower)
        return levels[lower] * (1 - fraction) + levels[upper] * fraction
    }
}
