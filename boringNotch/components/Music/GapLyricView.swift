//
//  GapLyricView.swift
//  boringNotch
//
//  Synced lyrics drawn in the gap of the visualizer.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Lyrics in the gap

/// The synced lyric line to show right now, if any.
struct GapLyric {
    let text: String
    let start: Double
    let end: Double?
    let elapsed: Double
    /// True during the intro: the first line is shown dimmed until it is actually sung.
    let isUpcoming: Bool
    /// When the lyric source stamped each word, those stamps (else the fill is paced by word length).
    var wordTimings: [WordTiming]?

    /// Fade the text out just before the next line, so lines never hard-cut.
    var showText: Bool {
        guard let end, end - start > 0.9 else { return true }
        return elapsed < end - 0.22
    }

    /// 0…1 through the line's time slot (drives scrolling of long lines).
    var progress: Double {
        guard !isUpcoming else { return 0 }
        let duration = (end ?? start + 4) - start
        guard duration > 1.4 else { return 0 }
        return min(1, max(0, (elapsed - start - 0.6) / (duration - 1.4)))
    }

    private var duration: Double { max(0.5, (end ?? start + 4) - start) }

    /// Karaoke: 0…1 fill across the line, word by word, finishing just before the next line.
    var fillProgress: Double {
        guard !isUpcoming else { return 0 }
        let span = max(0.4, duration - 0.25)
        let t = (elapsed - start) / span
        if let timings = wordTimings, timings.count > 1 {
            return KaraokeTiming.fill(
                at: t, words: timings.map { Substring($0.text.trimmingCharacters(in: .whitespaces)) },
                lineDuration: span, wordStarts: timings.map(\.offset))
        }
        return KaraokeTiming.fill(at: t, words: text.split(separator: " "))
    }

    /// Typewriter: 0…1 of the characters revealed. Types at ~20 chars/s but never takes
    /// more than 45% of the line's slot, so short lines don't crawl.
    var revealProgress: Double {
        guard !isUpcoming else { return 0 }
        let typingTime = min(duration * 0.45, Double(text.count) * 0.05 + 0.1)
        return min(1, max(0, (elapsed - start) / max(0.1, typingTime)))
    }

    @MainActor
    static func current(at date: Date, musicManager: MusicManager, lyrics: LyricsService) -> GapLyric? {
        guard !lyrics.isFetchingLyrics, !lyrics.syncedLyrics.isEmpty else { return nil }
        let elapsed = musicManager.estimatedPlaybackPosition(at: date)
        let context = lyrics.lyricLineContext(at: elapsed)
        let text = context.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }  // instrumental break
        if context.endTime == nil && elapsed - context.startTime > 8 { return nil }  // song outro
        return GapLyric(
            text: text, start: context.startTime, end: context.endTime, elapsed: elapsed,
            isUpcoming: context.startTime > elapsed, wordTimings: lyrics.lineWords[context.startTime])
    }
}

@MainActor
enum LyricMetrics {
    static let fontSize: CGFloat = 10.5
    private static var cachedText = ""
    private static var cachedWidth: CGFloat = 0

    static func usesArabicScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    static func font(for text: String) -> Font {
        usesArabicScript(text)
            ? .custom("Vazirmatn-Regular", size: fontSize)
            : .system(size: fontSize, weight: .semibold, design: .rounded)
    }

    static func width(of text: String) -> CGFloat {
        if text == cachedText { return cachedWidth }
        let base = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let nsFont: NSFont = usesArabicScript(text)
            ? (NSFont(name: "Vazirmatn-Regular", size: fontSize) ?? base)
            : (base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base)
        cachedText = text
        cachedWidth = ceil((text as NSString).size(withAttributes: [.font: nsFont]).width)
        return cachedWidth
    }
}

struct BlurModifier: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

/// The lyric line between the two bar groups. Pulses slightly on the beat, scrolls if too
/// long, and arrives/leaves according to `style`.
struct GapLyricView: View {
    let lyric: GapLyric?
    let gapWidth: CGFloat
    let beat: Float
    let style: NotchLyricStyle
    let albumColorText: Bool
    let palette: VisualizerPalette

    private static let blurIn = AnyTransition.modifier(active: BlurModifier(radius: 5), identity: BlurModifier(radius: 0))
    private static let blurOut = AnyTransition.modifier(active: BlurModifier(radius: 4), identity: BlurModifier(radius: 0))
    private static let fadeOut = AnyTransition.opacity
        .combined(with: .offset(y: -4))
        .combined(with: .scale(scale: 0.96))
        .combined(with: blurOut)

    private var transition: AnyTransition {
        switch style {
        case .fade:
            .asymmetric(
                insertion: .opacity.combined(with: .offset(y: 5)).combined(with: .scale(scale: 0.9)).combined(with: Self.blurIn),
                removal: Self.fadeOut)
        case .karaoke:
            .asymmetric(insertion: .opacity.combined(with: Self.blurIn), removal: .opacity.combined(with: Self.blurOut))
        case .typewriter:
            .asymmetric(insertion: .opacity, removal: Self.fadeOut)
        case .carousel:
            .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity))
        }
    }

    private var animation: Animation {
        style == .carousel
            ? .spring(response: 0.34, dampingFraction: 0.9)
            : .spring(response: 0.42, dampingFraction: 0.86)
    }

    private var available: CGFloat { max(0, gapWidth - 8) }
    private var textColor: Color { albumColorText ? palette.primary : palette.text }

    var body: some View {
        let holds = style.holdsUntilNextLine
        let key = lyric.map { "\($0.start)|\(holds || $0.showText)|\($0.isUpcoming)" } ?? "none"
        ZStack {
            if let lyric, holds || lyric.showText, available > 24 {
                line(lyric)
                    .opacity(lyric.isUpcoming && style != .karaoke ? 0.45 : 1)
                    .id(lyric.start)
                    .transition(transition)
            }
        }
        .frame(width: available, height: NotchBarsVisualizer.fullHeight)
        // The carousel slides lines through the frame edges, so clip it to the frame; other
        // styles get a generous clip so glows and drifts aren't cut off.
        .clipShape(Rectangle().inset(by: style == .carousel ? 0 : -24))
        .scaleEffect(1 + 0.05 * CGFloat(beat))
        .animation(animation, value: key)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func line(_ lyric: GapLyric) -> some View {
        let textWidth = max(1, LyricMetrics.width(of: lyric.text))
        let fitScale = min(1, available / textWidth)
        let text = styledText(lyric, textWidth: textWidth)
            .shadow(color: palette.glow.opacity(0.6), radius: 3)

        if fitScale >= 0.82 {
            text.scaleEffect(fitScale)
        } else {
            // Too long even when shrunk: scroll across the line's time slot, edges faded.
            let scale: CGFloat = 0.82
            let overflow = textWidth * scale - available
            let progress = style == .karaoke ? lyric.fillProgress : lyric.progress
            text
                .scaleEffect(scale)
                .offset(x: overflow / 2 - overflow * CGFloat(progress))
                .frame(width: available)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.1),
                            .init(color: .black, location: 0.9),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading, endPoint: .trailing)
                )
        }
    }

    private func plainText(_ string: String, color: Color) -> some View {
        Text(string)
            .font(LyricMetrics.font(for: string))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private func styledText(_ lyric: GapLyric, textWidth: CGFloat) -> some View {
        let rightToLeft = LyricMetrics.usesArabicScript(lyric.text)
        switch style {
        case .karaoke:
            // Dim copy underneath, full-colour copy on top revealed by a soft-edged sweep.
            let filled = textWidth * CGFloat(lyric.fillProgress)
            ZStack {
                plainText(lyric.text, color: albumColorText ? .white.opacity(0.4) : palette.text.opacity(0.35))
                plainText(lyric.text, color: albumColorText ? palette.primary : palette.text)
                    .mask(alignment: rightToLeft ? .trailing : .leading) {
                        HStack(spacing: 0) {
                            if rightToLeft {
                                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 6)
                            }
                            Rectangle().frame(width: filled)
                            if !rightToLeft {
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 6)
                            }
                        }
                    }
            }

        case .typewriter where !rightToLeft:
            // Untyped letters are laid out but clear, so the line never shifts as it types.
            let characters = Array(lyric.text)
            let revealed = Int((Double(characters.count) * lyric.revealProgress).rounded(.down))
            let typing = revealed < characters.count
            let blinkOn = Int(lyric.elapsed * 3).isMultiple(of: 2)
            let showCursor = !lyric.isUpcoming && (typing || (blinkOn && lyric.elapsed - lyric.start < 1.5))
            (Text(String(characters[..<revealed])).foregroundStyle(textColor)
                + Text("|").foregroundStyle(showCursor ? palette.secondary : .clear)
                + Text(String(characters[revealed...])).foregroundStyle(.clear))
                .font(LyricMetrics.font(for: lyric.text))
                .lineLimit(1)
                .fixedSize()

        default:
            plainText(lyric.text, color: textColor)
        }
    }
}
