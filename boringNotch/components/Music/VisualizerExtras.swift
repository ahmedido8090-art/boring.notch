//
//  VisualizerExtras.swift
//  boringNotch
//
//  The extra visualizer styles and the little bit of state some of them keep
//  (rings in flight, particles, the scrolling heartbeat trace). The geometry and
//  the trace maths are pure, so they are tested; the drawing is at the bottom.
//
//  The strip under the notch is only ~20 pt tall and as wide as the notch, so
//  every style is designed for a wide, short space with y = 0 at the notch edge:
//    radial       spokes fanning out from the notch's centre
//    mirror       bars growing up and down from a centre line
//    ledStack     segmented LED columns with a held peak segment
//    pulseRings   rings that spread from the notch on every beat
//    oscilloscope a glowing trace built from the spectrum
//    particles    bars that throw sparks on loud hits
//    aurora       soft ribbons that swell with the music
//    heartbeat    an ECG line that spikes on the kick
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

enum ECGTrace {
    /// One heartbeat: small P wave, the sharp R spike with its dips, then a T wave.
    static let beat: [Float] = [0.06, 0.14, 0.06, 0, -0.14, 0.95, -0.5, 0.1, 0.0, 0.1, 0.2, 0.12, 0.04, 0]
    /// Samples per second the trace scrolls at.
    static let sampleRate = 80.0

    /// Scrolls the trace by `count` samples, feeding a heartbeat in when one is pending. Pure.
    static func advance(samples: [Float], capacity: Int, count: Int, pending: [Float], beatHit: Bool, phase: Double) -> (samples: [Float], pending: [Float]) {
        var out = samples
        var queue = pending
        if beatHit && queue.isEmpty { queue = beat }
        for i in 0..<max(0, count) {
            let baseline = Float(0.025 * sin(phase * 7 + Double(i)))
            out.append(queue.isEmpty ? baseline : queue.removeFirst())
        }
        if out.count > capacity { out.removeFirst(out.count - capacity) }
        if out.count < capacity { out.insert(contentsOf: [Float](repeating: 0, count: capacity - out.count), at: 0) }
        return (out, queue)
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
    var rings: [Double] = []
    var particles: [SparkParticle] = []
    var trace: [Float] = []
    private var pendingBeat: [Float] = []
    private var wasBeat = false
    private var lastTime: Double?
    private var traceClock = 0.0
    private var random = SplitMix64(seed: 0xB071C)

    /// Advances whatever the style needs. Cheap for styles that need nothing.
    func update(style: NotchVisualizerStyle, frame: VisualizerFrame, now: Double, size: CGSize,
                tipY: (Float) -> Double, x: (Int) -> Double) {
        let dt = min(0.1, max(0.001, now - (lastTime ?? now - 1.0 / 60.0)))
        lastTime = now
        let beatEdge = frame.beat > 0.8 && !wasBeat
        if frame.beat < 0.5 { wasBeat = false } else if beatEdge { wasBeat = true }

        switch style {
        case .pulseRings:
            if beatEdge || frame.drop > 0.95 { rings.append(now) }
            rings.removeAll { now - $0 > Self.ringLife }
            if rings.count > 6 { rings.removeFirst(rings.count - 6) }
        case .particles:
            particles = SparkField.step(particles, now: now, dt: dt, height: Double(size.height))
            particles += SparkField.spawn(levels: frame.levels, tipY: tipY, x: x, beat: frame.beat, now: now, dt: dt,
                                          existing: particles.count, random: &random)
        case .heartbeat:
            traceClock += dt * ECGTrace.sampleRate
            let whole = Int(traceClock)
            traceClock -= Double(whole)
            let capacity = max(8, Int(size.width / 1.6))
            let result = ECGTrace.advance(samples: trace, capacity: capacity, count: min(whole, 12), pending: pendingBeat,
                                          beatHit: beatEdge, phase: now)
            trace = result.samples
            pendingBeat = result.pending
        default:
            break
        }
    }

    static let ringLife = 1.15
}

// MARK: - Style properties

extension NotchVisualizerStyle {
    /// Styles that draw themselves instead of filling a bar-shaped path.
    var drawsItself: Bool {
        switch self {
        case .pulseRings, .oscilloscope, .aurora, .heartbeat: true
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
        [.radial, .pulseRings, .oscilloscope, .aurora, .heartbeat, .particles].contains(style)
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
        case .pulseRings: rings(frame, extras, now, shading, glow, gap, &context, size)
        case .oscilloscope: scope(frame, now, shading, glow, gap, &context, size)
        case .aurora: aurora(frame, now, shading, &context, size)
        case .heartbeat: heartbeat(extras, frame, shading, glow, &context, size)
        default: break
        }
    }

    private static func rings(_ frame: VisualizerFrame, _ extras: VisualizerExtras, _ now: Double, _ shading: GraphicsContext.Shading,
                              _ glow: Color, _ gap: CGFloat, _ context: inout GraphicsContext, _ size: CGSize) {
        // With lyrics showing, the rings start at the two edges of the gap and spread outward, away from the words.
        let sources: [CGFloat] = gap > 1 ? [size.width / 2 - gap / 2, size.width / 2 + gap / 2] : [size.width / 2]
        let reach = gap > 1 ? max(10, (size.width - gap) / 2) : size.width * 0.5
        for cx in sources {
            // A faint resting arc so the style reads before the first beat.
            var rest = Path()
            let restX = gap > 1 ? 9 : size.width * 0.09, restY = size.height * 0.34
            for s in 0...24 {
                let theta = Double.pi * Double(s) / 24
                let point = CGPoint(x: cx + cos(theta) * restX, y: sin(theta) * restY)
                if s == 0 { rest.move(to: point) } else { rest.addLine(to: point) }
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 2))
                layer.opacity = 0.5 + 0.5 * Double(frame.beat)
                layer.stroke(rest, with: .color(glow), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
            }
            context.stroke(rest, with: shading, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            for born in extras.rings {
                let progress = min(1, (now - born) / ExtendedStyleRenderer.ringLifeSeconds)
                let eased = 1 - pow(1 - progress, 2.2)
                let rx = reach * eased
                let ry = size.height * 1.25 * eased
                var arc = Path()
                let steps = 48
                for s in 0...steps {
                    let theta = Double.pi * Double(s) / Double(steps)
                    let point = CGPoint(x: cx + cos(theta) * rx, y: sin(theta) * ry)
                    if s == 0 { arc.move(to: point) } else { arc.addLine(to: point) }
                }
                var ring = context
                ring.opacity = pow(1 - progress, 1.6) * (0.55 + 0.45 * Double(max(frame.beat, frame.drop)))
                ring.drawLayer { layer in
                    layer.addFilter(.blur(radius: 2))
                    layer.stroke(arc, with: .color(glow), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                ring.stroke(arc, with: shading, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
        }
    }

    fileprivate static let ringLifeSeconds = VisualizerExtras.ringLife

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

    private static func aurora(_ frame: VisualizerFrame, _ now: Double, _ shading: GraphicsContext.Shading,
                               _ context: inout GraphicsContext, _ size: CGSize) {
        guard !frame.levels.isEmpty else { return }
        let steps = max(24, Int(size.width / 3))
        for layer in 0..<3 {
            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 0, y: 0))
            for s in 0...steps {
                let u = Double(s) / Double(steps)
                let band = Int(u * Double(frame.levels.count - 1))
                let level = Double(frame.levels[min(band, frame.levels.count - 1)])
                let sway = sin(u * (5 + 3 * Double(layer)) + now * (0.5 + 0.23 * Double(layer)) + Double(layer) * 2.1) * (2.4 + Double(layer))
                let depth = size.height * (0.18 + 0.5 * level * (1 - 0.22 * Double(layer))) + sway
                ribbon.addLine(to: CGPoint(x: size.width * u, y: max(1, min(size.height, depth))))
            }
            ribbon.addLine(to: CGPoint(x: size.width, y: 0))
            ribbon.closeSubpath()
            var ctx = context
            ctx.blendMode = .plusLighter
            ctx.opacity = (0.42 - 0.08 * Double(layer)) * (0.7 + 0.3 * Double(frame.gain))
            // Brightest at the notch edge, dissolving toward the bottom of the strip.
            ctx.clipToLayer { mask in
                mask.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(colors: [.black, .black.opacity(0.35), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            ctx.addFilter(.blur(radius: 2 + Double(layer)))
            ctx.fill(ribbon, with: shading)
        }
    }

    private static func heartbeat(_ extras: VisualizerExtras, _ frame: VisualizerFrame, _ shading: GraphicsContext.Shading,
                                  _ glow: Color, _ context: inout GraphicsContext, _ size: CGSize) {
        let samples = extras.trace
        guard samples.count > 1 else { return }
        let mid = size.height / 2
        let amplitude = size.height / 2 - 1.5
        let step = size.width / CGFloat(samples.count - 1)
        var path = Path()
        for (i, value) in samples.enumerated() {
            let point = CGPoint(x: CGFloat(i) * step, y: mid - CGFloat(value) * amplitude)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        // The line fades out toward the old end, like a monitor's sweep.
        var line = context
        line.clipToLayer { mask in
            mask.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [.clear, .black]), startPoint: .zero, endPoint: CGPoint(x: size.width * 0.7, y: 0)))
        }
        line.drawLayer { layer in
            layer.addFilter(.blur(radius: 2.5))
            layer.stroke(path, with: .color(glow), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        line.stroke(path, with: shading, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
        // The head of the trace.
        if let last = samples.last {
            let head = CGPoint(x: size.width - 1, y: mid - CGFloat(last) * amplitude)
            let radius = 1.6 + 1.6 * CGFloat(frame.beat)
            context.fill(Path(ellipseIn: CGRect(x: head.x - radius, y: head.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white))
        }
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
