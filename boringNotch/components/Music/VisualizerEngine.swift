//
//  VisualizerEngine.swift
//  boringNotch
//
//  Palette, per-frame state and the analysis engine behind NotchBarsVisualizer.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Palette

/// Turns the album-art colours into a punchy two-colour palette: saturation and brightness
/// are pushed up, and `hueShift` lets the whole palette drift with the music.
struct VisualizerPalette {
    /// Bass side.
    let primary: Color
    /// Treble side: the artwork's second colour, or a neighbouring hue if it has none.
    let secondary: Color
    let glow: Color
    let cap: Color
    /// Lyric text: a pale tint of the album colour so it stays readable.
    let text: Color

    init(primary base: NSColor?, secondary second: NSColor?, hueShift: CGFloat, beat: Float) {
        let flash = CGFloat(beat) * 0.35
        guard let (hue, saturation) = Self.hueAndSaturation(base), saturation >= 0.1 else {
            // No artwork colour (or monochrome artwork): clean white-to-silver, no fake tint.
            primary = Self.color(hue: 0, saturation: 0, brightness: 1, flash: 0)
            secondary = Self.color(hue: 0, saturation: 0, brightness: 0.78, flash: flash)
            glow = .white.opacity(0.5)
            cap = .white
            text = .white
            return
        }

        let vivid = min(1, max(0.8, saturation * 1.5))
        let mainHue = Self.wrap(hue + hueShift)
        let otherHue: CGFloat
        let otherSaturation: CGFloat
        if let (h2, s2) = Self.hueAndSaturation(second), s2 >= 0.1 {
            otherHue = Self.wrap(h2 + hueShift)
            otherSaturation = min(1, max(0.75, s2 * 1.5))
        } else {
            otherHue = Self.wrap(mainHue + 0.08)
            otherSaturation = vivid * 0.9
        }

        primary = Self.color(hue: mainHue, saturation: vivid, brightness: 1, flash: flash * 0.6)
        secondary = Self.color(hue: otherHue, saturation: otherSaturation, brightness: 1, flash: flash)
        glow = Self.color(hue: mainHue, saturation: vivid, brightness: 1, flash: 0).opacity(0.9)
        cap = Self.color(hue: otherHue, saturation: 0.3, brightness: 1, flash: 0)
        text = Self.color(hue: mainHue, saturation: vivid, brightness: 1, flash: 0.6)
    }

    private static func hueAndSaturation(_ color: NSColor?) -> (CGFloat, CGFloat)? {
        guard let rgb = color?.usingColorSpace(.deviceRGB) else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return (hue, saturation)
    }

    private static func wrap(_ hue: CGFloat) -> CGFloat {
        let h = hue.truncatingRemainder(dividingBy: 1)
        return h < 0 ? h + 1 : h
    }

    /// `flash` blends toward white for beat highlights.
    private static func color(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, flash: CGFloat) -> Color {
        let base = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        guard flash > 0.001, let blended = base.blended(withFraction: flash, of: .white) else {
            return Color(nsColor: base)
        }
        return Color(nsColor: blended)
    }
}

// MARK: - Engine

struct VisualizerFrame {
    var levels: [Float]
    var peaks: [Float]
    /// False for bars hidden behind the lyric gap.
    var visible: [Bool]
    /// 0…1 pulse that spikes on a detected beat and decays over ~200 ms.
    var beat: Float
    /// Smoothed volume gain, 0…1.
    var gain: Float
    /// Palette hue offset (fraction of the colour wheel) that drifts with the music.
    var hueShift: Float
    /// 0…1, spikes when a drop lands and fades over about a second.
    var drop: Float
}

/// Per-view analysis state. Everything is time-based so it behaves the same at any frame rate.
final class VisualizerEngine {
    /// Below this, a band counts as silence and never lights up or moves the auto-gain.
    private static let silenceDB: Float = -72
    /// Auto-gain reference limits: never boost quieter than this or attenuate past 0 dBFS.
    private static let minReferenceDB: Float = -40
    private static let maxReferenceDB: Float = 0
    /// How fast the reference relaxes after a loud passage.
    private static let referenceReleaseDBPerSecond: Float = 4
    private static let peakHoldSeconds: Double = 0.45
    private static let peakFallPerSecond: Float = 0.9
    private static let minBeatInterval: Double = 0.22

    private var bandLevels: [Float] = []
    private var reference: Float = -24
    private var bassAverage: Float = -60
    private var beat: Float = 0
    private var kickLevel: Float = 0
    private var lastBeatTime: Double = 0
    private var gain: Float = 1
    private var bars: [Float] = []
    private var peaks: [Float] = []
    private var peakHoldUntil: [Double] = []
    private var visible: [Bool] = []
    private var lastTime: Double?
    private var gapWidth: CGFloat = 0
    private var lastGapTime: Double?
    /// Beat value from the most recent frame, for the lyric text to pulse with.
    private(set) var lastBeat: Float = 0
    private(set) var lastHueShift: Float = 0
    private var colorPhase: Double = 0
    private var colorPhaseTarget: Double = 0
    private var breath: Float = 0
    var artwork = ArtworkTransition()
    /// State for the extra styles (the sparks).
    let extras = VisualizerExtras()
    // Inputs for auto style, set by the view each frame.
    /// Identifies the song (see `SongStyleMemory.key`); a change starts the analysis over.
    var autoSongKey = ""
    /// The styles auto may use; empty means all.
    var autoAllowed: [NotchVisualizerStyle] = []
    var autoCover: ArtworkProfile?
    /// What this song settled on last time, if anything.
    var autoRemembered: NotchVisualizerStyle?
    /// Set once, after the analysis window, when a new song's look is decided; the view saves it and clears it.
    var homeToRemember: NotchVisualizerStyle?
    private var lastSongKey = ""
    private var liftUntil = -Double.infinity
    private var drawnStyle: NotchVisualizerStyle?
    private var drawnSince = -Double.infinity
    /// Samples (at about 60 a second) of music heard before a song's look is final: roughly 15 seconds.
    static let homeSamples = 900
    private var tempo = TempoTracker()
    private var drops = DropDetector()
    private var mood = MoodAnalyzer()
    private var styleSelector = StyleSelector()
    private var dropLevel: Float = 0
    private var lastAudioTime: Double = 0
    private var moodSamples = 0
    private var idleAmount = 0.0

    /// Auto style: a remembered song opens in its own look straight away; a new one is judged after a few seconds,
    /// settled for good after about 15, and nudged to a punchier style for a while after a drop.
    private func recommendStyle(now: Double) {
        let options = autoAllowed.isEmpty ? NotchVisualizerStyle.allCases : autoAllowed
        var home: NotchVisualizerStyle?
        if let remembered = autoRemembered, options.contains(remembered) {
            home = remembered
        } else if moodSamples > 300 {
            home = StyleScorer.best(.init(character: mood.character, bpm: tempo.bpm, texture: autoCover?.texture), allowed: options)
            if moodSamples == Self.homeSamples, !lastSongKey.isEmpty { homeToRemember = home }
        }
        guard let home else { return }
        var pick = home
        if now < liftUntil {
            pick = StyleScorer.best(.init(character: mood.character, bpm: tempo.bpm, texture: autoCover?.texture, lifted: true), allowed: options)
        }
        _ = styleSelector.update(recommended: pick, now: now)
    }

    /// 0…1 for how far into a quick fade-in the style is, restarting whenever the style changes.
    func styleFade(for style: NotchVisualizerStyle, now: Double) -> Double {
        if drawnStyle != style {
            // The very first style appears at once; later changes fade in over half a second.
            drawnSince = drawnStyle == nil ? -.infinity : now
            drawnStyle = style
        }
        return min(1, max(0, (now - drawnSince) / 0.5))
    }

    /// The style to draw: the user's pick, or (with auto style on) what the music suggests.
    func activeStyle(manual: NotchVisualizerStyle, auto: Bool) -> NotchVisualizerStyle {
        auto ? (styleSelector.current ?? manual) : manual
    }

    /// Eases the lyric gap open/closed (~250 ms) so the bars part smoothly.
    func stepGap(now: Double, target: CGFloat) -> CGFloat {
        let dt = min(0.1, max(0.001, now - (lastGapTime ?? now - 1.0 / 60.0)))
        lastGapTime = now
        gapWidth += (target - gapWidth) * CGFloat(1 - pow(1 - 0.12, dt * 60))
        if abs(target - gapWidth) < 0.3 { gapWidth = target }
        return gapWidth
    }

    func step(
        now: Double, bandsDB: [Float]?, volumeGain: Float, sensitivity: Float,
        barCount: Int, mirrored: Bool, beatEnabled: Bool, gapHalfFraction: Float = 0,
        colorMotion: Bool = false, tempoPulse: Bool = false, dropBurst: Bool = false, autoStyle: Bool = false,
        idleMotion: Bool = false
    ) -> VisualizerFrame {
        let dt = Float(min(0.1, max(0.001, now - (lastTime ?? now - 1.0 / 60.0))))
        lastTime = now
        let frames = dt * 60
        /// Converts a per-60fps-frame easing coefficient to this frame's duration.
        func ease(_ perFrame: Float) -> Float { 1 - powf(1 - perFrame, frames) }

        gain += (volumeGain - gain) * ease(0.18)
        var beatHit = false
        if autoSongKey != lastSongKey {
            // A new song starts the analysis over, even without a gap of silence between the two.
            lastSongKey = autoSongKey
            tempo.reset()
            mood = MoodAnalyzer()
            styleSelector.reset()
            moodSamples = 0
            liftUntil = -.infinity
            homeToRemember = nil
        }

        if let db = bandsDB, !db.isEmpty {
            if bandLevels.count != db.count { bandLevels = [Float](repeating: 0, count: db.count) }
            let frameMax = db.max() ?? Self.silenceDB
            let audible = frameMax > Self.silenceDB

            // Auto-gain: the reference jumps up to loud moments and drifts down slowly, so
            // quiet tracks still fill the space and loud masters don't sit pinned at the top.
            if audible {
                if frameMax > reference {
                    reference += (frameMax - reference) * ease(0.3)
                } else {
                    reference -= Self.referenceReleaseDBPerSecond * dt
                }
                reference = min(Self.maxReferenceDB, max(Self.minReferenceDB, reference))
            }
            let window: Float = 44 - 18 * sensitivity
            let top = reference - 1.5
            let bottom = top - window

            for i in db.indices {
                let target: Float = db[i] < Self.silenceDB ? 0 : min(1, max(0, (db[i] - bottom) / window))
                let coefficient: Float = target > bandLevels[i] ? 0.6 : 0.16
                bandLevels[i] += (target - bandLevels[i]) * ease(coefficient)
            }

            // Beat: bass jumping well above its own recent average.
            let bassCount = min(4, db.count)
            let bass = db.prefix(bassCount).reduce(0, +) / Float(bassCount)
            let threshold: Float = 7 - 4 * sensitivity
            if beatEnabled, audible, bass - bassAverage > threshold, now - lastBeatTime > Self.minBeatInterval {
                beat = 1
                beatHit = true
                lastBeatTime = now
                tempo.registerBeat(at: now)
            }
            if audible { bassAverage += (bass - bassAverage) * ease(0.05) }

            if audible {
                lastAudioTime = now
                let mean = db.reduce(0, +) / Float(db.count)
                if dropBurst || autoStyle, drops.update(now: now, bassDB: bass, meanDB: mean) {
                    if dropBurst {
                        dropLevel = 1
                        beat = 1
                        beatHit = true
                    }
                    // A drop lifts the look to a punchier style for a while.
                    liftUntil = now + 18
                }
                if autoStyle {
                    mood.update(bandsDB: db)
                    moodSamples += 1
                    recommendStyle(now: now)
                }
            }
        } else {
            for i in bandLevels.indices { bandLevels[i] *= powf(0.85, frames) }
            // Silence for a few seconds usually means the track changed: start the analysis over.
            if now - lastAudioTime > 3, moodSamples > 0 || tempo.interval != nil {
                tempo.reset()
                mood = MoodAnalyzer()
                styleSelector.reset()
                moodSamples = 0
            }
        }
        dropLevel *= powf(0.96, frames)
        beat = beatEnabled ? beat * powf(0.87, frames) : 0
        if NotchPulse.shared.kickPending {
            NotchPulse.shared.kickPending = false
            kickLevel = 1
        }
        kickLevel *= powf(0.9, frames)

        // Colour motion: the palette hue sways faster when the music is louder and gets a
        // nudge on every beat.
        let energy = bandLevels.isEmpty ? 0 : bandLevels.reduce(0, +) / Float(bandLevels.count)
        colorPhaseTarget += Double(dt) * (0.3 + 2.2 * Double(energy * gain)) + (beatHit ? 0.6 : 0)
        colorPhase += (colorPhaseTarget - colorPhase) * Double(ease(0.08))
        lastHueShift = colorMotion ? Float(0.05 * sin(colorPhase)) : 0

        // Breathing follows the beat with a quick attack so the notch swells rather than
        // jumps. Volume only softens it a little (muted still means none), otherwise
        // normal listening levels shrink it to nothing.
        // Between detected hits the known tempo keeps the pulse going, so a missed or
        // masked beat doesn't leave a hole in the rhythm.
        let steadyBeat: Float = tempoPulse ? Float(tempo.pulse(at: now)) * 0.6 : 0
        let beatOut = max(beat, kickLevel, steadyBeat)
        let breathTarget = beatOut * powf(gain, 0.35)
        breath += (breathTarget - breath) * ease(breathTarget > breath ? 0.7 : 0.14)
        NotchPulse.shared.breath = breath
        NotchPulse.shared.bpm = Float(tempo.bpm ?? 0)
        NotchPulse.shared.drop = dropLevel

        if bars.count != barCount {
            bars = [Float](repeating: 0, count: barCount)
            peaks = [Float](repeating: 0, count: barCount)
            peakHoldUntil = [Double](repeating: 0, count: barCount)
            visible = [Bool](repeating: true, count: barCount)
        }
        // Idle ripple: fades in after a moment of silence, and stops altogether after ~25 s
        // (a paused-looking track shouldn't keep animating forever).
        let silentFor = now - lastAudioTime
        let wantIdle = idleMotion && lastAudioTime > 0 && silentFor > 1.2 && silentFor < 25
        idleAmount += ((wantIdle ? 1 : 0) - idleAmount) * Double(ease(0.06))
        // Half the gap as a fraction of half the width (0 = no gap).
        let gap = min(0.9, max(0, gapHalfFraction))
        for i in 0..<barCount {
            let u = barCount > 1 ? Float(i) / Float(barCount - 1) : 0.5
            let fromCenter = abs(u - 0.5) * 2
            if gap > 0, fromCenter < gap {
                visible[i] = false
                bars[i] = 0
                peaks[i] = 0
                continue
            }
            visible[i] = true
            let position: Float
            if mirrored && barCount > 2 {
                // Bass in the middle (or right beside the lyric), treble toward both edges.
                position = (fromCenter - gap) / (1 - gap)
            } else if gap > 0 {
                // Left half covers the lower bands, right half the upper ones.
                let half = (fromCenter - gap) / (1 - gap) / 2
                position = u < 0.5 ? 0.5 - half : 0.5 + half
            } else {
                position = u
            }
            var level = Self.sample(bandLevels, at: position) * gain
            if idleAmount > 0.001 {
                // A slow ripple while the track is silent, so the bars don't just flatline.
                level = max(level, Float(idleAmount) * (0.07 + 0.05 * sinf(Float(now) * 1.4 + position * 7)) * gain)
            }
            bars[i] = level
            if level >= peaks[i] {
                peaks[i] = level
                peakHoldUntil[i] = now + Self.peakHoldSeconds
            } else if now > peakHoldUntil[i] {
                peaks[i] = max(level, peaks[i] - Self.peakFallPerSecond * dt)
            }
        }
        lastBeat = beatOut * gain
        return VisualizerFrame(
            levels: bars, peaks: peaks, visible: visible, beat: beatOut * gain, gain: gain, hueShift: lastHueShift,
            drop: dropLevel * gain)
    }

    /// Cosine-interpolates `bands` at `position` (0…1 across the band list).
    private static func sample(_ bands: [Float], at position: Float) -> Float {
        guard bands.count > 1 else { return bands.first ?? 0 }
        let scaled = position * Float(bands.count - 1)
        let lower = min(Int(scaled), bands.count - 1)
        let upper = min(lower + 1, bands.count - 1)
        let t = (1 - cos((scaled - Float(lower)) * .pi)) / 2
        return bands[lower] * (1 - t) + bands[upper] * t
    }
}
