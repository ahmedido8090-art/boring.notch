//
//  MusicAnalysis.swift
//  boringNotch
//
//  The audio-analysis pieces behind the visualizer, kept free of UI and of
//  any clock so they can be tested with made-up data:
//  • TempoTracker  – beats in, BPM and a steady pulse out
//  • DropDetector  – spots the moment a breakdown explodes back into the track
//  • MoodAnalyzer  – what the music sounds like (bassy, bright, busy…) and the
//                    visualizer style that suits it
//  • KaraokeTiming – how a line's fill moves word by word
//

import Foundation

// MARK: - Tempo

struct TempoTracker {
    /// Folded range: faster or slower tempos are halved/doubled into it.
    static let bpmRange = 70.0...170.0

    private var beats: [Double] = []
    private let capacity = 14

    private(set) var interval: Double?
    /// 0…1 — how regular the recent beats are.
    private(set) var confidence: Double = 0

    var bpm: Double? { interval.map { 60 / $0 } }

    mutating func registerBeat(at time: Double) {
        if let last = beats.last {
            // A long silence starts a fresh measurement.
            if time - last > 2.5 { reset() }
        }
        beats.append(time)
        if beats.count > capacity { beats.removeFirst(beats.count - capacity) }
        recompute()
    }

    mutating func reset() {
        beats.removeAll()
        interval = nil
        confidence = 0
    }

    private mutating func recompute() {
        guard beats.count >= 5 else { interval = nil; confidence = 0; return }
        let gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }.filter { $0 > 0.15 }
        guard gaps.count >= 4 else { interval = nil; confidence = 0; return }
        var median = gaps.sorted()[gaps.count / 2]
        // Fold into a musical tempo.
        let slowest = 60 / Self.bpmRange.lowerBound, fastest = 60 / Self.bpmRange.upperBound
        while median < fastest { median *= 2 }
        while median > slowest { median /= 2 }
        // Count gaps that are a whole number of beats long, give or take 12%.
        let consistent = gaps.filter { gap in
            let beatsInGap = max(1, (gap / median).rounded())
            return abs(gap - beatsInGap * median) < 0.12 * median
        }.count
        interval = median
        confidence = Double(consistent) / Double(gaps.count)
    }

    /// 0…1 pulse that peaks at each predicted beat; 0 until the tempo is trustworthy.
    func pulse(at time: Double) -> Double {
        guard let interval, confidence >= 0.65, let last = beats.last, time - last < 4 else { return 0 }
        let phase = ((time - last) / interval).truncatingRemainder(dividingBy: 1)
        // Sharp attack just after the beat, smooth decay: (cos)^6 around the beat.
        let distance = min(phase, 1 - phase)
        let c = cos(distance * .pi)
        return pow(max(0, c), 8)
    }
}

// MARK: - Drops

struct DropDetector {
    /// dB the bass must jump above the last second to count.
    var jumpDB: Float = 10
    /// dB the preceding stretch must sit below the long-term level (the breakdown).
    var breakdownDB: Float = 4
    var cooldown = 8.0

    private var shortAverage: Float?
    private var longAverage: Float?
    private var recentBass: [(time: Double, value: Float)] = []
    private var quietSince: Double?
    private var lastDrop = -Double.infinity

    /// Feed one analysis frame. Returns true on the frame a drop lands.
    mutating func update(now: Double, bassDB: Float, meanDB: Float) -> Bool {
        longAverage = longAverage.map { $0 + (meanDB - $0) * 0.004 } ?? meanDB
        shortAverage = shortAverage.map { $0 + (meanDB - $0) * 0.03 } ?? meanDB

        recentBass.append((now, bassDB))
        recentBass.removeAll { now - $0.time > 1.0 }
        let baseline = recentBass.isEmpty ? bassDB : recentBass.map(\.value).reduce(0, +) / Float(recentBass.count)

        // Track how long the music has been well under its usual level.
        if let long = longAverage, let short = shortAverage, short < long - breakdownDB {
            quietSince = quietSince ?? now
        } else if let long = longAverage, let short = shortAverage, short > long - 1 {
            // Back to normal — but remember a breakdown for a moment so the drop can fire.
            if let since = quietSince, now - since < 0.6 { quietSince = nil }
        }

        guard let since = quietSince, now - since >= 1.2,
              bassDB - baseline >= jumpDB, now - lastDrop >= cooldown else { return false }
        lastDrop = now
        quietSince = nil
        return true
    }
}

// MARK: - Mood

struct MoodAnalyzer {
    enum Character: Equatable {
        /// Bass-forward, punchy: electronic, hip-hop.
        case driving
        /// Bright and steady: acoustic, classical, vocals.
        case airy
        /// Slow and smooth, little treble: ambient, lo-fi.
        case mellow
        /// Busy and full-range: rock, pop.
        case busy
    }

    private(set) var bassShare: Double = 0.35
    private(set) var brightness: Double = 0.4
    private(set) var activity: Double = 0.1
    private var previous: [Float]?
    private var samples = 0

    /// `bandsDB` runs low → high frequency. Smoothed over roughly the last 8 seconds
    /// (at 60 updates/s); silent frames are ignored.
    mutating func update(bandsDB: [Float]) {
        guard bandsDB.count >= 6, (bandsDB.max() ?? -100) > -60 else { return }
        let power = bandsDB.map { Double(powf(10, $0 / 10)) }
        let total = power.reduce(0, +)
        guard total > 0 else { return }
        let bassCount = max(2, bandsDB.count / 6)
        let bass = power.prefix(bassCount).reduce(0, +) / total
        let weighted = power.enumerated().reduce(0) { $0 + Double($1.offset) * $1.element } / total
        let centroid = weighted / Double(bandsDB.count - 1)

        var flux = 0.0
        if let previous, previous.count == bandsDB.count {
            flux = zip(bandsDB, previous).reduce(0) { $0 + Double(abs($1.0 - $1.1)) } / Double(bandsDB.count) / 12
        }
        previous = bandsDB

        let k = samples < 30 ? 0.3 : 0.004
        bassShare += (bass - bassShare) * k
        brightness += (centroid - brightness) * k
        activity += (min(flux, 1) - activity) * k
        samples += 1
    }

    var character: Character {
        if bassShare > 0.55 { return .driving }
        if activity < 0.07 { return brightness > 0.3 ? .airy : .mellow }
        if brightness > 0.33 || activity > 0.2 { return .busy }
        return .mellow
    }

    /// The styles that suit each kind of music. The first is the classic pick; `seed` (e.g. a track's
    /// hash) chooses among the rest so different songs get different looks, but one song always the same.
    static func styles(for character: Character) -> [NotchVisualizerStyle] {
        switch character {
        case .driving: [.bars, .ledStack, .particles, .radial]
        case .airy: [.wave, .oscilloscope, .mirror]
        case .mellow: [.liquid, .mirror, .oscilloscope]
        case .busy: [.dots, .particles, .radial, .ledStack]
        }
    }


    func suggestedStyle() -> NotchVisualizerStyle {
        switch character {
        case .driving: .bars
        case .airy: .wave
        case .mellow: .liquid
        case .busy: .dots
        }
    }
}

/// Chooses a style from everything we know about a track: how it sounds, how fast it is, what the cover looks
/// like and whether the song is currently in a high-energy part. Pure, so the same song always gets the same answer.
enum StyleScorer {
    struct Input: Equatable {
        var character: MoodAnalyzer.Character
        var bpm: Double?
        var texture: ArtworkProfile.Texture?
        /// True just after a drop: favours the punchy styles until things calm down again.
        var lifted = false
    }

    static let punchy: Set<NotchVisualizerStyle> = [.bars, .ledStack, .particles, .radial]

    /// 0 slow, 1 medium, 2 fast.
    static func tempoClass(_ bpm: Double) -> Int { bpm < 92 ? 0 : (bpm < 125 ? 1 : 2) }

    private static func idealTempo(_ style: NotchVisualizerStyle) -> Int {
        switch style {
        case .liquid, .wave: 0
        case .mirror, .oscilloscope, .dots, .bars: 1
        case .ledStack, .particles, .radial: 2
        }
    }

    private static func suits(_ texture: ArtworkProfile.Texture, _ style: NotchVisualizerStyle) -> Bool {
        switch texture {
        case .sharp: [.bars, .ledStack, .radial].contains(style)
        case .painterly: [.liquid, .mirror, .wave].contains(style)
        case .smooth: [.wave, .oscilloscope, .liquid].contains(style)
        case .grainy: [.particles, .dots, .oscilloscope].contains(style)
        }
    }

    static func score(_ style: NotchVisualizerStyle, _ input: Input) -> Double {
        let pool = MoodAnalyzer.styles(for: input.character)
        let mood = pool.firstIndex(of: style).map { [1, 0.85, 0.7, 0.55][min($0, 3)] } ?? 0.1
        let tempo = input.bpm.map { [1, 0.5, 0][abs(tempoClass($0) - idealTempo(style))] } ?? 0.5
        let art = input.texture.map { suits($0, style) ? 1.0 : 0.25 } ?? 0.5
        let lift = input.lifted ? (punchy.contains(style) ? 0.8 : -0.4) : 0
        return 1.6 * mood + tempo + art + lift
    }

    /// The best of `allowed` (all styles when empty). Ties go to the style listed first.
    static func best(_ input: Input, allowed: [NotchVisualizerStyle] = NotchVisualizerStyle.allCases) -> NotchVisualizerStyle {
        let options = allowed.isEmpty ? NotchVisualizerStyle.allCases : allowed
        return options.reduce(options[0]) { score($1, input) > score($0, input) + 1e-9 ? $1 : $0 }
    }
}

/// Remembers the look each song settled on, so it opens that way next time. Pure; the newest entries are kept.
enum SongStyleMemory {
    static let capacity = 500

    static func key(title: String, artist: String) -> String {
        (title.trimmingCharacters(in: .whitespacesAndNewlines) + " — " + artist.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
    }

    /// Entries are "key\tstyle", oldest first.
    static func lookup(_ entries: [String], key: String) -> NotchVisualizerStyle? {
        guard !key.isEmpty else { return nil }
        for entry in entries.reversed() {
            let parts = entry.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, parts[0] == key { return NotchVisualizerStyle(rawValue: String(parts[1])) }
        }
        return nil
    }

    static func remember(_ entries: [String], key: String, style: NotchVisualizerStyle) -> [String] {
        guard !key.isEmpty, !key.contains("\t") else { return entries }
        var out = entries.filter { !$0.hasPrefix(key + "\t") }
        out.append(key + "\t" + style.rawValue)
        if out.count > capacity { out.removeFirst(out.count - capacity) }
        return out
    }
}

/// Switches style only when a new one has been recommended for a while, and
/// not more often than every `minimumDwell` seconds — so it never flickers.
struct StyleSelector {
    var settleTime = 6.0
    var minimumDwell = 25.0

    private(set) var current: NotchVisualizerStyle?
    private var candidate: NotchVisualizerStyle?
    private var candidateSince = 0.0
    private var changedAt = -Double.infinity

    mutating func update(recommended: NotchVisualizerStyle, now: Double) -> NotchVisualizerStyle {
        guard let active = current else {
            current = recommended
            changedAt = now
            return recommended
        }
        if recommended == active {
            candidate = nil
            return active
        }
        if candidate != recommended {
            candidate = recommended
            candidateSince = now
        }
        if now - candidateSince >= settleTime, now - changedAt >= minimumDwell {
            current = recommended
            changedAt = now
            candidate = nil
        }
        return current ?? recommended
    }

    mutating func reset() {
        current = nil
        candidate = nil
        changedAt = -.infinity
    }
}

// MARK: - Karaoke

enum KaraokeTiming {
    /// Where the fill sits (0…1 of the line's width) when `t` (0…1) of the line's time has passed.
    /// Without real word timings each word gets time in proportion to its letters; the fill
    /// sweeps through a word and holds for a breath at its end.
    /// With `wordStarts` (seconds relative to the line start, one per word) those are used instead.
    static func fill(at t: Double, words: [Substring], lineDuration: Double? = nil, wordStarts: [Double]? = nil) -> Double {
        let clamped = min(max(t, 0), 1)
        guard words.count > 1 else { return clamped }
        let lengths = words.map { Double($0.count) + 0.6 }
        let totalLength = lengths.reduce(0, +)
        let widths = lengths.map { $0 / totalLength }

        var starts: [Double]
        var ends: [Double]
        if let wordStarts, let lineDuration, wordStarts.count == words.count, lineDuration > 0 {
            starts = wordStarts.map { min(max($0 / lineDuration, 0), 1) }
            ends = starts.enumerated().map { index, start in index + 1 < starts.count ? starts[index + 1] : 1 }
        } else {
            starts = []
            ends = []
            var cursor = 0.0
            for width in widths {
                starts.append(cursor)
                cursor += width
                ends.append(cursor)
            }
        }

        var fillBefore = 0.0
        for index in words.indices {
            let start = starts[index], end = ends[index]
            let sweepEnd = start + (end - start) * 0.82   // the last 18% of a word's slot is a pause
            if clamped >= sweepEnd {
                fillBefore += widths[index]
            } else if clamped > start {
                let progress = (clamped - start) / max(sweepEnd - start, 0.0001)
                // Ease in-out so the fill leans into each word.
                let eased = progress * progress * (3 - 2 * progress)
                return fillBefore + widths[index] * eased
            } else {
                return fillBefore
            }
        }
        return min(fillBefore, 1)
    }
}
