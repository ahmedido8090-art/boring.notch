//
//  NotificationRipple.swift
//  boringNotch
//
//  A short waveform ripple that spreads from the notification pill when it
//  lands. Every app gets its own: chat apps ring softly, mail swells, work
//  tools ripple like a wave, others beat like an equaliser. Apps without a
//  hand-picked style get one derived from their bundle ID, so the same app
//  always looks the same.
//

import SwiftUI

struct RippleStyle: Equatable {
    enum Shape: Equatable {
        /// Concentric outlines spreading out.
        case rings
        /// One outline whose edge undulates like a waveform.
        case wave
        /// A single slow, soft swell.
        case pulse
        /// Equaliser bars bursting from the bottom edge.
        case bars
    }

    var shape: Shape
    /// Outlines (rings), bars, or wobble lobes (wave).
    var count: Int
    var duration: Double
    /// Sideways wobble of a wave's edge, in points.
    var amplitude: Double

    static func forApp(_ bundleID: String?) -> RippleStyle {
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return RippleStyle(shape: .rings, count: 2, duration: 1.2, amplitude: 0) }
        for (needle, style) in presets where id.contains(needle) { return style }
        // Stable across launches (String.hashValue isn't): a simple FNV-1a.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let shapes: [Shape] = [.rings, .wave, .pulse, .bars]
        return RippleStyle(
            shape: shapes[Int(hash % 4)],
            count: 2 + Int((hash >> 8) % 4),
            duration: 1.0 + Double((hash >> 16) % 5) * 0.1,
            amplitude: 2 + Double((hash >> 24) % 4)
        )
    }

    private static let presets: [(String, RippleStyle)] = [
        ("mobilesms", .init(shape: .rings, count: 3, duration: 1.1, amplitude: 0)),
        ("whatsapp", .init(shape: .rings, count: 2, duration: 1.0, amplitude: 0)),
        ("telegram", .init(shape: .rings, count: 3, duration: 1.3, amplitude: 0)),
        ("signal", .init(shape: .rings, count: 2, duration: 1.2, amplitude: 0)),
        ("discord", .init(shape: .bars, count: 18, duration: 1.1, amplitude: 0)),
        ("slack", .init(shape: .wave, count: 5, duration: 1.4, amplitude: 4)),
        ("teams", .init(shape: .wave, count: 3, duration: 1.4, amplitude: 3)),
        ("apple.mail", .init(shape: .pulse, count: 1, duration: 1.6, amplitude: 0)),
        ("outlook", .init(shape: .pulse, count: 1, duration: 1.5, amplitude: 0)),
        ("calendar", .init(shape: .bars, count: 12, duration: 1.2, amplitude: 0)),
        ("reminders", .init(shape: .rings, count: 1, duration: 1.4, amplitude: 0)),
        ("facetime", .init(shape: .wave, count: 4, duration: 1.6, amplitude: 5)),
    ]
}

/// Draws one ripple, `elapsed` seconds in. Renders nothing once it has finished.
struct NotificationRippleView: View {
    let style: RippleStyle
    let color: Color
    let pillSize: CGSize
    let start: Date

    /// How far outside the pill the ripple may reach (the drop's host view clips beyond that).
    static let reach: CGFloat = 26

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 45)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                draw(&context, size: size, elapsed: elapsed)
            }
            .opacity(elapsed < style.duration ? 1 : 0)
        }
        .allowsHitTesting(false)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, elapsed: Double) {
        let progress = min(max(elapsed / style.duration, 0), 1)
        guard progress < 1 else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let half = CGSize(width: pillSize.width / 2, height: pillSize.height / 2)

        switch style.shape {
        case .rings:
            for index in 0..<style.count {
                let t = progress - Double(index) * 0.16
                guard t > 0 else { continue }
                let e = Self.reach * CGFloat(Self.easeOut(min(t / 0.84, 1)))
                stroke(&context, outline(center, half, grow: e, lobes: 0, amplitude: 0, phase: 0),
                       opacity: 0.55 * (1 - min(t / 0.84, 1)), width: 2)
            }
        case .wave:
            let e = Self.reach * 0.55 * CGFloat(Self.easeOut(progress))
            let fade = 1 - progress
            for layer in 0..<2 {
                let phase = elapsed * 9 + Double(layer) * 1.7
                stroke(&context, outline(center, half, grow: e + CGFloat(layer) * 5, lobes: style.count * 2, amplitude: CGFloat(style.amplitude) * CGFloat(fade), phase: phase),
                       opacity: (layer == 0 ? 0.6 : 0.3) * fade, width: 2)
            }
        case .pulse:
            let e = Self.reach * CGFloat(Self.easeOut(progress))
            var layer = context
            layer.addFilter(.blur(radius: 6))
            stroke(&layer, outline(center, half, grow: e * 0.8, lobes: 0, amplitude: 0, phase: 0), opacity: 0.7 * (1 - progress), width: 8)
        case .bars:
            let count = max(style.count, 4)
            let span = pillSize.width - 56
            let step = span / CGFloat(count)
            let baseY = center.y + half.height - 6
            for i in 0..<count {
                // Each bar rises quickly, then falls; neighbours are out of phase.
                let wobble = 0.5 + 0.5 * sin(elapsed * 14 + Double(i) * 1.9)
                let envelope = sin(min(progress, 1) * .pi)
                let height = CGFloat(envelope * (0.35 + 0.65 * wobble)) * (Self.reach - 4) + 1
                let x = center.x - span / 2 + step * (CGFloat(i) + 0.5)
                let rect = CGRect(x: x - 1.5, y: baseY, width: 3, height: height + 6)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color.opacity(0.6 * (1 - progress * 0.7))))
            }
        }
    }

    private func stroke(_ context: inout GraphicsContext, _ path: Path, opacity: Double, width: CGFloat) {
        context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: width)
    }

    /// A rounded-rectangle-ish outline `grow` points outside the pill, its edge
    /// displaced by a sine wave with `lobes` crests when `amplitude` > 0.
    private func outline(_ center: CGPoint, _ half: CGSize, grow: CGFloat, lobes: Int, amplitude: CGFloat, phase: Double) -> Path {
        var path = Path()
        let steps = 120
        for step in 0...steps {
            let angle = Double(step) / Double(steps) * 2 * .pi
            let c = cos(angle), s = sin(angle)
            // Superellipse (n = 4) hugs a pill better than an ellipse.
            let px = Double(half.width + grow) * copysign(pow(abs(c), 0.5), c)
            let py = Double(half.height + grow) * copysign(pow(abs(s), 0.5), s)
            let wobble = amplitude * CGFloat(sin(Double(lobes) * angle + phase))
            let length = hypot(px, py)
            let scale = length > 0 ? (length + Double(wobble)) / length : 1
            let point = CGPoint(x: center.x + px * scale, y: center.y + py * scale)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    private static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
}
