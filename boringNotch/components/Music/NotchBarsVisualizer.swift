//
//  NotchBarsVisualizer.swift
//  boringNotch
//
//  Spectrum visualizer that hangs from the bottom edge of the closed notch while
//  real-time audio capture is running. Raw band levels come from AudioCaptureManager;
//  this file adds auto-gain, volume scaling, beat pulses, peak caps, mirroring,
//  four drawing styles, a moving two-colour album-art palette, lyrics in a centre
//  gap, and the beat signal that makes the notch "breathe".
//

import AppKit
import Defaults
import SwiftUI

struct NotchBarsVisualizer: View {
    /// Height of a full-scale bar.
    static let fullHeight: CGFloat = 16
    /// Frame height; the extra room lets beat pulses overshoot `fullHeight`.
    static let totalHeight: CGFloat = 20

    @ObservedObject var musicManager = MusicManager.shared
    @Default(.notchVisualizerAlbumColors) var albumColors
    @Default(.notchVisualizerColorMotion) var colorMotion
    @Default(.notchVisualizerStyle) var style
    @Default(.notchVisualizerTempoPulse) var tempoPulse
    @Default(.notchVisualizerDropBurst) var dropBurst
    @Default(.notchVisualizerAutoStyle) var autoStyle
    @Default(.notchVisualizerArtBars) var artBars
    @Default(.notchVisualizerCoverGlow) var coverGlow
    @Default(.notchVisualizerPerAppStyle) var perAppStyle
    @Default(.notchVisualizerAutoStyles) var allowedStyles
    @Default(.notchVisualizerSongStyles) var songStyles
    @Default(.notchVisualizerAppStyles) var appStyles
    @Default(.notchVisualizerIdleMotion) var idleMotion
    @ObservedObject private var performance = PerformanceGovernor.shared
    @ObservedObject private var night = NightModeClock.shared
    @Default(.notchVisualizerSensitivity) var sensitivity
    @Default(.notchVisualizerMirrored) var mirrored
    @Default(.notchVisualizerPeakCaps) var peakCaps
    @Default(.notchVisualizerBeatPulse) var beatPulse
    @Default(.notchVisualizerLyrics) var lyricsInGap
    @Default(.notchVisualizerBreathing) var breathing
    @Default(.notchVisualizerLyricStyle) var lyricStyle
    @Default(.notchVisualizerLyricAlbumColor) var lyricAlbumColor
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var banners = NotchBannerCenter.shared
    @Default(.notificationMusicInterplay) var notificationInterplay

    @State private var engine = VisualizerEngine()

    private let barWidth: CGFloat = 3
    private let spacing: CGFloat = 2
    private let minHeight: CGFloat = 2
    /// How far a beat stretches the bars (fraction of their height).
    private let beatStretch: CGFloat = 0.25

    var body: some View {
        let primary: NSColor? = albumColors ? (musicManager.vibrantColor ?? musicManager.avgColor) : nil
        let secondary: NSColor? = albumColors ? musicManager.vibrantSecondaryColor : nil
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: performance.frameInterval)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let lyric = lyricsInGap && !lyrics.syncedLyrics.isEmpty
                    ? GapLyric.current(at: timeline.date, musicManager: musicManager, lyrics: lyrics)
                    : nil
                let gapTarget: CGFloat = lyric.map {
                    min(geometry.size.width * 0.62, max(56, LyricMetrics.width(of: $0.text) + 16))
                } ?? 0
                let gap = engine.stepGap(now: now, target: gapTarget)

                ZStack(alignment: .top) {
                    Canvas { context, size in
                        let count = max(1, Int((size.width + spacing) / (barWidth + spacing)))
                        let songKey = SongStyleMemory.key(title: musicManager.songTitle, artist: musicManager.artistName)
                        if engine.autoSongKey != songKey {
                            engine.autoSongKey = songKey
                            engine.autoRemembered = SongStyleMemory.lookup(songStyles, key: songKey)
                        }
                        engine.autoAllowed = allowedStyles.compactMap(NotchVisualizerStyle.init(rawValue:))
                        engine.autoCover = musicManager.artworkProfile
                        if let decided = engine.homeToRemember {
                            engine.homeToRemember = nil
                            songStyles = SongStyleMemory.remember(songStyles, key: songKey, style: decided)
                        }
                        let frame = engine.step(
                            now: now,
                            bandsDB: AudioCaptureManager.shared.latestDetailedBandsDB(),
                            volumeGain: Self.volumeGain(),
                            sensitivity: Float(sensitivity),
                            barCount: count,
                            mirrored: mirrored,
                            beatEnabled: beatPulse,
                            gapHalfFraction: Float(gap / max(1, size.width)),
                            colorMotion: colorMotion,
                            tempoPulse: tempoPulse && beatPulse && !NotchAccessibility.reduceMotion,
                            dropBurst: dropBurst && beatPulse && !NotchAccessibility.reduceMotion,
                            autoStyle: autoStyle,
                            idleMotion: idleMotion && !performance.saving && !NotchAccessibility.reduceMotion
                        )
                        let palette = VisualizerPalette(
                            primary: primary, secondary: secondary, hueShift: CGFloat(frame.hueShift), beat: frame.beat)
                        let cover = albumColors ? engine.artwork.update(musicManager.artworkProfile, now: now) : nil
                        let mood = cover?.intensity ?? 1
                        let barColors: [Color]? = cover.map { profile in
                            let flash = Double(frame.beat) * 0.3 * mood + Double(frame.drop) * 0.55
                            return VisualizerColoring.barColors(
                                profile: profile, count: count, mirrored: mirrored,
                                hueShift: Double(frame.hueShift), flash: min(flash, 0.85)
                            ).map { Color(red: $0.r, green: $0.g, blue: $0.b) }
                        }
                        if breathing {
                            // Follow the notch's swelling bottom edge so the bars stay attached.
                            context.translateBy(
                                x: 0, y: CGFloat(NotchPulse.shared.breath) * NotchBreathing<Rectangle>.maxBottomGrowth)
                        }
                        let activeStyle = engine.activeStyle(manual: chosenStyle, auto: autoStyle)
                        let strip = (used: CGFloat(count) * barWidth + CGFloat(count - 1) * spacing, _: 0)
                        let stripX = (size.width - strip.used) / 2
                        engine.extras.update(
                            style: activeStyle, frame: frame, now: now, size: size,
                            tipY: { Double(min(size.height, (minHeight + (Self.fullHeight - minHeight) * CGFloat($0)))) },
                            x: { Double(stripX + CGFloat($0) * (barWidth + spacing) + barWidth / 2) })
                        let fade = engine.styleFade(for: activeStyle, now: now)
                        if fade < 1 { context.opacity = fade }
                        draw(frame, style: activeStyle, palette: palette, count: count, now: now, extras: engine.extras,
                             cover: cover, barColors: barColors,
                             soft: albumColors ? musicManager.artworkSoft : nil, gap: gap, in: &context, size: size)
                    }
                    GapLyricView(
                        lyric: lyric,
                        gapWidth: gap,
                        beat: engine.lastBeat,
                        style: lyricStyle,
                        albumColorText: lyricAlbumColor,
                        palette: VisualizerPalette(
                            primary: primary, secondary: secondary, hueShift: CGFloat(engine.lastHueShift), beat: 0)
                    )
                    // Lyrics step back while a notification is on screen.
                    .opacity(notificationInterplay && banners.active != nil ? 0.15 : 1)
                    .animation(.easeInOut(duration: 0.4), value: banners.active != nil)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.totalHeight)
    }

    /// The style for the app that's playing, when "remember per app" is on and one was picked for it.
    private var chosenStyle: NotchVisualizerStyle {
        guard perAppStyle, let bundle = musicManager.bundleIdentifier,
              let raw = appStyles[bundle], let remembered = NotchVisualizerStyle(rawValue: raw) else { return style }
        return remembered
    }

    // MARK: - Drawing

    func draw(
        _ frame: VisualizerFrame, style: NotchVisualizerStyle, palette: VisualizerPalette, count: Int,
        now: Double, extras: VisualizerExtras, cover: ArtworkProfile?, barColors: [Color]?, soft: NSImage?,
        gap: CGFloat = 0, in context: inout GraphicsContext, size: CGSize
    ) {
        let used = CGFloat(count) * barWidth + CGFloat(count - 1) * spacing
        let originX = (size.width - used) / 2
        // A dark, muted cover calms the motion and glow; a bright, vivid one pushes them.
        let mood = CGFloat(cover?.intensity ?? 1)
        let stretch = 1 + beatStretch * mood * CGFloat(frame.beat) + 0.2 * mood * CGFloat(frame.drop)
        // Hard-edged covers get squarer bars; everything else keeps the round tips.
        let tipRadius: CGFloat = cover?.texture == .sharp ? 0.6 : barWidth / 2
        func x(_ index: Int) -> CGFloat { originX + CGFloat(index) * (barWidth + spacing) }
        func height(_ level: Float) -> CGFloat {
            min(size.height, (minHeight + (Self.fullHeight - minHeight) * CGFloat(level)) * stretch)
        }

        // Lyrics sit in a gap in the middle. Bar-built styles already skip it; the styles that draw
        // freely get a soft-edged cutout so nothing runs through the words.
        if gap > 1, ExtendedStyleRenderer.needsGapCutout(style) {
            ExtendedStyleRenderer.cutGap(&context, size: size, gap: gap)
        }

        var shape = Path()
        switch style {
        case .oscilloscope:
            break
        case .mirror:
            let mid = size.height / 2
            for i in 0..<count where frame.visible[i] {
                let h = max(minHeight, height(frame.levels[i]) * 0.9)
                shape.addRoundedRect(in: CGRect(x: x(i), y: mid - h / 2, width: barWidth, height: h),
                                     cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2))
            }
        case .radial:
            var spokes = Path()
            if gap > 1 {
                // Lyrics are showing: one fan on each side of them, each using the room it has.
                let side = Double(max(8, (size.width - gap) / 2))
                for run in Self.visibleRuns(frame.visible) {
                    let centerX = run.lowerBound < count / 2 ? side / 2 : Double(size.width) - side / 2
                    for (k, i) in run.enumerated() {
                        let spoke = RadialLayout.spoke(index: k, count: run.count, size: size, level: min(1, frame.levels[i] * Float(stretch)),
                                                       centerX: centerX, halfWidth: side / 2)
                        spokes.move(to: spoke.from)
                        spokes.addLine(to: spoke.to)
                    }
                }
            } else {
                for i in 0..<count where frame.visible[i] {
                    // Bass at the centre of the fan, treble toward both edges, so it is symmetric.
                    let mirroredIndex = Int((abs(2 * Double(i) / Double(max(1, count - 1)) - 1) * Double(count - 1)).rounded())
                    let spoke = RadialLayout.spoke(index: i, count: count, size: size, level: min(1, frame.levels[min(mirroredIndex, count - 1)] * Float(stretch)))
                    spokes.move(to: spoke.from)
                    spokes.addLine(to: spoke.to)
                }
            }
            shape = spokes.strokedPath(StrokeStyle(lineWidth: 2, lineCap: .round))
        case .ledStack:
            let pitch: CGFloat = 2.7
            let segment: CGFloat = 1.8
            for i in 0..<count where frame.visible[i] {
                let lit = max(1, Int((height(frame.levels[i]) / pitch).rounded(.down)))
                for d in 0..<lit {
                    shape.addRect(CGRect(x: x(i), y: CGFloat(d) * pitch, width: barWidth, height: segment))
                }
                // The held peak is one lit segment floating above the column.
                let peak = Int((height(frame.peaks[i]) / pitch).rounded(.down))
                if peak > lit, CGFloat(peak) * pitch + segment <= size.height {
                    shape.addRect(CGRect(x: x(i), y: CGFloat(peak) * pitch, width: barWidth, height: segment))
                }
            }
        case .bars, .particles:
            for i in 0..<count where frame.visible[i] {
                let rect = CGRect(x: x(i), y: 0, width: barWidth, height: height(frame.levels[i]))
                shape.addPath(
                    UnevenRoundedRectangle(bottomLeadingRadius: tipRadius, bottomTrailingRadius: tipRadius)
                        .path(in: rect))
            }
        case .dots:
            let pitch = barWidth + 1
            for i in 0..<count where frame.visible[i] {
                let lit = max(1, Int((height(frame.levels[i]) / pitch).rounded()))
                for d in 0..<lit {
                    shape.addEllipse(in: CGRect(x: x(i), y: CGFloat(d) * pitch, width: barWidth, height: barWidth))
                }
            }
        case .wave:
            shape = wavePath(frame, count: count, x: { x($0) + barWidth / 2 }, height: height)
        case .liquid:
            // Slightly fat bars plus a thin "pool" along the notch edge; blurring and then
            // thresholding the alpha melts them into one gooey shape (see the fill below).
            for run in Self.visibleRuns(frame.visible) {
                shape.addRect(CGRect(x: x(run.lowerBound) - 1, y: -2, width: x(run.upperBound) - x(run.lowerBound) + barWidth + 2, height: 4.5))
            }
            for i in 0..<count where frame.visible[i] {
                let rect = CGRect(x: x(i) - 0.75, y: -1, width: barWidth + 1.5, height: height(frame.levels[i]) + 1.5)
                shape.addRoundedRect(in: rect, cornerSize: CGSize(width: (barWidth + 1.5) / 2, height: (barWidth + 1.5) / 2))
            }
        }

        // Fades out as the device volume goes down, so volume changes are visible at a glance.
        context.opacity = (0.45 + 0.55 * Double(frame.gain)) * night.factor
        // Low frequencies take the primary album colour, high ones the secondary.
        let gradient: Gradient
        if let barColors, barColors.count > 1 {
            // One stop per bar: each wears the colour of the cover above it.
            gradient = Gradient(stops: barColors.enumerated().map {
                .init(color: $0.element, location: CGFloat($0.offset) / CGFloat(barColors.count - 1))
            })
        } else {
            let colors = mirrored
                ? [palette.secondary, palette.primary, palette.secondary]
                : [palette.primary, palette.secondary]
            gradient = Gradient(colors: colors)
        }
        let shading = GraphicsContext.Shading.linearGradient(
            gradient,
            startPoint: CGPoint(x: originX, y: 0),
            endPoint: CGPoint(x: originX + used, y: 0)
        )
        // Brightens the tips a touch so the bars read as lit from the notch.
        let highlight = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [.white.opacity(0), .white.opacity(0.28)]),
            startPoint: .zero,
            endPoint: CGPoint(x: 0, y: Self.fullHeight)
        )

        if style.drawsItself {
            ExtendedStyleRenderer.draw(style: style, frame: frame, extras: extras, now: now, shading: shading,
                                       glow: palette.glow, gap: gap, in: &context, size: size)
            return
        }

        // The cover glowing faintly behind the bars, brighter on the beat.
        if coverGlow, let soft {
            var backdrop = context
            backdrop.opacity = 0.14 + 0.3 * Double(frame.beat)
            backdrop.addFilter(.blur(radius: 5))
            backdrop.clipToLayer { mask in
                mask.fill(
                    Path(CGRect(x: originX, y: -2, width: used, height: size.height)),
                    with: .linearGradient(Gradient(colors: [.black, .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.9)))
            }
            backdrop.draw(backdrop.resolve(Image(nsImage: soft)), in: CGRect(x: originX, y: -2, width: used, height: size.height * 1.1))
        }

        // Soft glow underneath makes the colour read even over busy wallpapers.
        context.drawLayer { glow in
            glow.addFilter(.blur(radius: cover?.texture == .painterly ? 4 : 3))
            glow.opacity = min(1, (0.55 + 0.35 * Double(frame.beat)) * Double(mood))
            if barColors != nil { glow.fill(shape, with: shading) } else { glow.fill(shape, with: .color(palette.glow)) }
        }

        if style == .wave {
            var area = Path()
            for run in Self.visibleRuns(frame.visible) {
                var segment = wavePath(frame, count: count, x: { x($0) + barWidth / 2 }, height: height, only: run)
                segment.addLine(to: CGPoint(x: x(run.upperBound) + barWidth / 2, y: 0))
                segment.addLine(to: CGPoint(x: x(run.lowerBound) + barWidth / 2, y: 0))
                segment.closeSubpath()
                area.addPath(segment)
            }
            var fill = context
            fill.opacity *= 0.45
            fill.fill(area, with: shading)
            context.stroke(shape, with: shading, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        } else if style == .liquid {
            var liquid = context
            liquid.clipToLayer { mask in
                // Filters apply in reverse order of adding: blur first, then threshold.
                mask.addFilter(.alphaThreshold(min: 0.5, color: .black))
                mask.addFilter(.blur(radius: 2.2))
                mask.fill(shape, with: .color(.black))
            }
            let bounds = Path(CGRect(origin: .zero, size: size))
            liquid.fill(bounds, with: shading)
            liquid.blendMode = .plusLighter
            liquid.fill(bounds, with: highlight)
        } else {
            if artBars, let soft {
                // The blurred cover shows through the bars, kept vivid so it reads on black.
                var art = context
                art.clip(to: shape)
                art.addFilter(.saturation(1.35))
                art.addFilter(.brightness(0.12))
                art.draw(art.resolve(Image(nsImage: soft)), in: CGRect(x: originX, y: 0, width: used, height: size.height))
                var tint = context
                tint.opacity *= 0.25
                tint.fill(shape, with: shading)
            } else {
                context.fill(shape, with: shading)
            }
            var lit = context
            lit.blendMode = .plusLighter
            lit.fill(shape, with: highlight)
            if cover?.texture == .grainy {
                // A fixed, uneven dimming per bar reads as the cover's grain.
                var grain = Path()
                for i in 0..<count where frame.visible[i] && i % 3 == 1 {
                    grain.addRect(CGRect(x: x(i), y: 0, width: barWidth, height: size.height))
                }
                var speckle = context
                speckle.blendMode = .destinationOut
                speckle.clip(to: shape)
                speckle.fill(grain, with: .color(.black.opacity(0.22)))
            }
        }

        if style == .particles {
            ExtendedStyleRenderer.drawSparks(extras.particles, now: now, color: .white, in: &context)
        }

        if peakCaps && [.bars, .dots, .liquid, .particles].contains(style) {
            var caps = Path()
            for i in 0..<count where frame.visible[i] && frame.peaks[i] > 0.04 {
                let y = height(frame.peaks[i]) + 1
                guard y + 1.5 <= size.height else { continue }
                if style == .liquid {
                    // Little droplets instead of flat caps.
                    caps.addEllipse(in: CGRect(x: x(i) + 0.25, y: y + 0.5, width: 2.5, height: 2.5))
                } else {
                    caps.addRoundedRect(
                        in: CGRect(x: x(i), y: y, width: barWidth, height: 1.5),
                        cornerSize: CGSize(width: 0.75, height: 0.75))
                }
            }
            context.fill(caps, with: .color(palette.cap))
        }
    }

    /// Smooth curve through the visible bar tips (midpoint quadratic smoothing), one
    /// sub-path per contiguous run so the curve breaks around the lyric gap.
    private func wavePath(
        _ frame: VisualizerFrame, count: Int, x: (Int) -> CGFloat, height: (Float) -> CGFloat,
        only runOnly: ClosedRange<Int>? = nil
    ) -> Path {
        var path = Path()
        let runs = runOnly.map { [$0] } ?? Self.visibleRuns(frame.visible)
        for run in runs {
            let points = run.map { CGPoint(x: x($0), y: height(frame.levels[$0])) }
            path.move(to: points[0])
            guard points.count > 1 else { continue }
            for i in 1..<points.count {
                let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2, y: (points[i - 1].y + points[i].y) / 2)
                path.addQuadCurve(to: mid, control: points[i - 1])
            }
            path.addLine(to: points[points.count - 1])
        }
        return path
    }

    private static func visibleRuns(_ visible: [Bool]) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        var start: Int?
        for i in visible.indices {
            if visible[i] {
                if start == nil { start = i }
            } else if let s = start {
                runs.append(s...(i - 1))
                start = nil
            }
        }
        if let s = start { runs.append(s...(visible.count - 1)) }
        return runs
    }

    /// The process tap captures audio before system volume is applied, so scale by the
    /// output volume ourselves: 0 when muted, 1 at full volume, slightly concave so low
    /// volumes stay visible. Devices without a volume control get 1.
    private static func volumeGain() -> Float {
        let volume = VolumeManager.shared
        guard volume.hasVolumeControl else { return 1 }
        if volume.isMuted { return 0 }
        return powf(max(0, min(1, volume.rawVolume)), 0.75)
    }
}
