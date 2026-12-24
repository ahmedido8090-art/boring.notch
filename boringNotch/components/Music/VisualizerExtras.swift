//
//  VisualizerExtras.swift
//  boringNotch
//
//  The extra visualizer styles and the little bit of state some of them keep
//  (the sparks the particles style throws). The geometry and
//  the trace maths are pure, so they are tested; the drawing is at the bottom.
//
//  The strip under the notch is only ~20 pt tall and as wide as the notch, so
//  every style is designed for a wide, short space with y = 0 at the notch edge:
//    radial       spokes fanning out from the notch's centre
//    mirror       bars growing up and down from a centre line
//    ledStack     segmented LED columns with a held peak segment
//    oscilloscope a glowing trace built from the spectrum
//    particles    bars that throw sparks on loud hits
//

import SwiftUI

// MARK: - Pure pieces

/// A tiny deterministic random source, so particle behaviour can be tested.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// 0..<1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

enum RadialLayout {
    /// One spoke of the fan: from the inner radius out to a length set by the level.
    /// The fan covers the lower half-plane (angles 8°…172°), stretched to the strip.
    /// `centerX` and `halfWidth` place the fan; by default it spans the whole strip.
    static func spoke(index: Int, count: Int, size: CGSize, level: Float, centerX: Double? = nil, halfWidth: Double? = nil) -> (from: CGPoint, to: CGPoint) {
        let u = count > 1 ? Double(index) / Double(count - 1) : 0.5
        let angle = Double.pi * (0.045 + 0.91 * u)
        let a = (halfWidth ?? Double(size.width) / 2) * 0.94
        let b = Double(size.height) * 0.96
        let inner = 0.22
        let outer = inner + (1 - inner) * Double(min(max(level, 0), 1))
        let centre = CGPoint(x: centerX ?? Double(size.width) / 2, y: 0)
        func point(_ t: Double) -> CGPoint {
            CGPoint(x: centre.x + cos(angle) * a * t, y: sin(angle) * b * t)
        }
        return (point(inner), point(max(outer, inner + 0.04)))
    }
}

enum Oscilloscope {
    /// The trace's height (-1…1) at `u` (0…1 across the width) and time `t`, built by summing a sine per
    /// spectrum band whose strength is that band's level. The strip has no raw waveform, so this is the
    /// spectrum drawn as a wave: loud bass gives slow swells, treble adds ripples.
    static func value(levels: [Float], u: Double, t: Double) -> Double {
        guard !levels.isEmpty else { return 0 }
        let voices = min(8, levels.count)
        var sum = 0.0
        var weight = 0.0
        for k in 0..<voices {
            let position = voices > 1 ? Double(k) / Double(voices - 1) : 0
            let level = Double(levels[min(levels.count - 1, Int(position * Double(levels.count - 1)))])
            let cycles = 1.0 + Double(k) * 1.6
            let speed = 2.0 + Double(k) * 1.3
            sum += level * sin(2 * .pi * cycles * u + speed * t + Double(k) * 0.9)
            weight += level
        }
        // Normalised by the loudest possible case so it never leaves -1…1, but still scales with loudness.
        let energy = min(1, weight / Double(voices) * 2.2)
        return weight > 0.0001 ? (sum / weight) * energy : 0
    }
}

struct SparkParticle: Equatable {
    var x: Double
    var y: Double
    var vx: Double
    var vy: Double
    var born: Double
    var life: Double
    var size: Double
}

enum SparkField {
    static let limit = 70

    /// Moves, ages and removes particles; fades are computed when drawing. Pure given the inputs.
    static func step(_ particles: [SparkParticle], now: Double, dt: Double, height: Double) -> [SparkParticle] {
        particles.compactMap { p in
            guard now - p.born < p.life else { return nil }
            var q = p
            q.x += p.vx * dt
            q.y += p.vy * dt
            q.vy *= 1 - min(1, 1.8 * dt)
            q.vx *= 1 - min(1, 2.2 * dt)
            return q.y <= height + 1 ? q : nil
        }
    }

    /// New sparks from the bars that are loud enough, more on a beat.
    static func spawn(
        levels: [Float], tipY: (Float) -> Double, x: (Int) -> Double, beat: Float, now: Double, dt: Double,
        existing: Int, random: inout SplitMix64
    ) -> [SparkParticle] {
        guard existing < limit else { return [] }
        var made: [SparkParticle] = []
        let chance = (0.6 + 2.2 * Double(beat)) * dt * 6
        for (i, level) in levels.enumerated() where level > 0.5 {
            guard random.unit() < chance * Double(level - 0.4) else { continue }
            made.append(SparkParticle(
                x: x(i), y: tipY(level), vx: (random.unit() - 0.5) * 14, vy: 10 + random.unit() * 22,
                born: now, life: 0.55 + random.unit() * 0.55, size: 1.6 + random.unit() * 1.6))
            if existing + made.count >= limit { break }
        }
        return made
    }
}

// MARK: - State kept per visualizer

final class VisualizerExtras {
    var particles: [SparkParticle] = []
    private var lastTime: Double?
    private var random = SplitMix64(seed: 0xB071C)

    /// Advances whatever the style needs. Cheap for styles that need nothing.
    func update(style: NotchVisualizerStyle, frame: VisualizerFrame, now: Double, size: CGSize,
                tipY: (Float) -> Double, x: (Int) -> Double) {
        let dt = min(0.1, max(0.001, now - (lastTime ?? now - 1.0 / 60.0)))
        lastTime = now
        switch style {
        case .particles:
            particles = SparkField.step(particles, now: now, dt: dt, height: Double(size.height))
            particles += SparkField.spawn(levels: frame.levels, tipY: tipY, x: x, beat: frame.beat, now: now, dt: dt,
                                          existing: particles.count, random: &random)
        default:
            break
        }
    }

}

// MARK: - Style properties

extension NotchVisualizerStyle {
    /// Styles that draw themselves instead of filling a bar-shaped path.
    var drawsItself: Bool {
        switch self {
        case .oscilloscope: true
        default: false
        }
    }

    /// Styles added after the original four.
    var isExtended: Bool {
        switch self {
        case .bars, .dots, .wave, .liquid: false
        default: true
        }
    }
}

// MARK: - Drawing

enum ExtendedStyleRenderer {
    /// Styles that are not built from per-bar visibility, so they can't skip the lyric gap on their own.
    static func needsGapCutout(_ style: NotchVisualizerStyle) -> Bool {
        [.radial, .oscilloscope, .particles].contains(style)
    }

    /// Everything drawn after this call disappears inside the lyric gap, fading out over a short ramp at its edges.
    static func cutGap(_ context: inout GraphicsContext, size: CGSize, gap: CGFloat, fade: CGFloat = 12) {
        let w = max(1, size.width)
        let left = max(0, (size.width - gap) / 2)
        let right = min(size.width, (size.width + gap) / 2)
        let stops: [Gradient.Stop] = [
            .init(color: .black, location: 0),
            .init(color: .black, location: max(0, (left - fade) / w)),
            .init(color: .clear, location: left / w),
            .init(color: .clear, location: right / w),
            .init(color: .black, location: min(1, (right + fade) / w)),
            .init(color: .black, location: 1),
        ]
        context.clipToLayer { mask in
            mask.fill(Path(CGRect(x: 0, y: -40, width: size.width, height: size.height + 80)),
                      with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
    }

    /// Draws a style that renders itself. `shading` is the album-colour gradient used by the bars.
    static func draw(
        style: NotchVisualizerStyle, frame: VisualizerFrame, extras: VisualizerExtras, now: Double,
        shading: GraphicsContext.Shading, glow: Color, gap: CGFloat = 0, in context: inout GraphicsContext, size: CGSize
    ) {
        switch style {
        case .oscilloscope: scope(frame, now, shading, glow, gap, &context, size)
        default: break
        }
    }

    private static func scope(_ frame: VisualizerFrame, _ now: Double, _ shading: GraphicsContext.Shading, _ glow: Color,
                              _ gap: CGFloat, _ context: inout GraphicsContext, _ size: CGSize) {
        let mid = size.height / 2
        let amplitude = size.height / 2 - 2
        var path = Path()
        let steps = max(24, Int(size.width / 2))
        for s in 0...steps {
            let u = Double(s) / Double(steps)
            // Pinned to the middle at both ends so the trace sits inside the strip. With lyrics showing,
            // the loud middle is cut away, so the trace stays full-strength right up to the gap instead.
            let window = gap > 1 ? min(1, sin(.pi * min(1, u / 0.1) / 2), sin(.pi * min(1, (1 - u) / 0.1) / 2)) : sin(.pi * u)
            let v = Oscilloscope.value(levels: frame.levels, u: u, t: now) * window
            let point = CGPoint(x: size.width * u, y: mid - v * amplitude)
            if s == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 3))
            layer.opacity = 0.7 + 0.3 * Double(frame.beat)
            layer.stroke(path, with: .color(glow), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
        }
        context.stroke(path, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
    }

    /// Sparks drawn over the bars for the particles style.
    static func drawSparks(_ particles: [SparkParticle], now: Double, color: Color, in context: inout GraphicsContext) {
        for p in particles {
            let age = (now - p.born) / p.life
            let alpha = pow(max(0, 1 - age), 1.4)
            context.fill(Path(ellipseIn: CGRect(x: p.x - p.size / 2, y: p.y - p.size / 2, width: p.size, height: p.size)),
                         with: .color(color.opacity(alpha)))
        }
    }
}
