//
//  BuddySkins.swift
//  boringNotch
//
//  Game-character outfits for the buddy. Each one is a small original
//  drawing of a character's most recognisable features — skin / fur colour,
//  hair, ears, tail, clothing, eye colour — drawn in three layers:
//    back  (behind him: tails, braids, ponytails),
//    front (on his head and body, under the face),
//    face  (over the face: iris colours, whiskers, cheeks).
//  Head space: origin at the centre of his body, y grows down, the top of
//  the head is at y = -0.97r. No game art is used.
//

import AppKit
import SwiftUI

extension BuddyAccessory {
    /// Outfits that turn him into the character also change his body colour.
    var bodyOverride: NSColor? {
        switch self {
        case .teemo: NSColor(red: 0.74, green: 0.5, blue: 0.27, alpha: 1)
        case .ahri: NSColor(red: 0.99, green: 0.86, blue: 0.79, alpha: 1)
        case .jett: NSColor(red: 0.94, green: 0.8, blue: 0.68, alpha: 1)
        case .phoenix: NSColor(red: 0.55, green: 0.35, blue: 0.23, alpha: 1)
        case .pikachu: NSColor(red: 1.0, green: 0.85, blue: 0.2, alpha: 1)
        default: nil
        }
    }
    var isCharacter: Bool { bodyOverride != nil }
}

private func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color { Color(red: r, green: g, blue: b).opacity(a) }
private func p(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPoint { CGPoint(x: x * r, y: y * r) }
private func stroke(_ w: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }
private func oval(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: (cx - w / 2) * r, y: (cy - h / 2) * r, width: w * r, height: h * r))
}

extension BuddyPainter {
    // MARK: Back layer

    static func drawSkinBack(_ g: inout GraphicsContext, _ skin: BuddyAccessory, r: CGFloat, time: TimeInterval) {
        let t = CGFloat(time)
        switch skin {
        case .ahri:
            // A fan of four fluffy white tails behind her, tips blushing pink.
            for (i, base) in Array([-1.3, -0.72, 0.72, 1.3] as [Double]).enumerated() {
                let sway = sin(t * 1.5 + CGFloat(i) * 0.9) * 0.07
                var tc = g
                tc.translateBy(x: 0, y: r * 0.95)
                tc.rotate(by: .radians(base + Double(sway)))
                let len: CGFloat = (i == 1 || i == 2) ? 2.9 : 2.6
                var tail = Path()
                tail.move(to: p(-0.16, 0, r))
                tail.addCurve(to: p(0, -len, r), control1: p(-0.9, -0.7, r), control2: p(-0.72, -len * 0.82, r))
                tail.addCurve(to: p(0.16, 0, r), control1: p(0.72, -len * 0.82, r), control2: p(0.9, -0.7, r))
                tail.closeSubpath()
                tc.fill(tail, with: .linearGradient(Gradient(colors: [c(1, 1, 1), c(0.98, 0.96, 1), c(1, 0.8, 0.9)]),
                                                    startPoint: p(0, 0, r), endPoint: p(0, -len, r)))
                tc.stroke(tail, with: .color(c(0.78, 0.72, 0.9)), style: stroke(r * 0.06))
            }
        case .jett:
            // A short ponytail flicking out behind, silvery with a blue tint.
            let flick = sin(t * 2.2) * 0.1
            var tc = g
            tc.translateBy(x: -r * 0.55, y: -r * 0.7)
            tc.rotate(by: .radians(Double(.pi + 0.6 + flick)))
            var tail = Path()
            tail.move(to: p(0, -0.28, r))
            tail.addQuadCurve(to: p(1.45, 0.0, r), control: p(0.8, -0.62, r))
            tail.addQuadCurve(to: p(0, 0.22, r), control: p(0.9, 0.62, r))
            tail.closeSubpath()
            tc.fill(tail, with: .linearGradient(Gradient(colors: [c(0.97, 0.98, 1), c(0.6, 0.78, 0.96)]), startPoint: p(0, 0, r), endPoint: p(2, 0, r)))
            tc.stroke(tail, with: .color(c(0.45, 0.6, 0.82)), style: stroke(r * 0.06))
        case .pikachu:
            // Lightning-bolt tail with a brown base.
            let wag = sin(t * 3) * 0.06
            var tc = g
            tc.translateBy(x: r * 0.7, y: r * 0.9)
            tc.rotate(by: .radians(Double(wag)))
            var bolt = Path()
            let pts: [(CGFloat, CGFloat)] = [(0, 0.15), (0.55, -0.3), (0.35, -0.55), (1.15, -1.05), (0.95, -1.3), (1.9, -2.05), (1.75, -1.2), (1.4, -1.35), (1.55, -0.55), (1.1, -0.65), (1.0, 0.05), (0.45, 0.3)]
            bolt.move(to: p(pts[0].0, pts[0].1, r))
            for q in pts.dropFirst() { bolt.addLine(to: p(q.0, q.1, r)) }
            bolt.closeSubpath()
            tc.fill(bolt, with: .color(c(1, 0.84, 0.15)))
            tc.stroke(bolt, with: .color(c(0.7, 0.5, 0.08)), style: stroke(r * 0.06))
            var base = Path()
            base.move(to: p(0, 0.15, r)); base.addLine(to: p(0.55, -0.3, r)); base.addLine(to: p(0.9, -0.1, r)); base.addLine(to: p(0.45, 0.3, r)); base.closeSubpath()
            tc.fill(base, with: .color(c(0.55, 0.33, 0.14)))
        default: break
        }
    }

    // MARK: Front layer (head and clothes, under the face)

    static func drawSkin(_ g: inout GraphicsContext, _ skin: BuddyAccessory, r: CGFloat, time: TimeInterval) {
        let t = CGFloat(time)
        let body = Path(ellipseIn: CGRect(x: -r * 1.04, y: -r * 0.97, width: r * 2.08, height: r * 1.94))

        switch skin {
        // ------------------------------------------------------------ Teemo
        case .teemo:
            let fur = c(0.74, 0.5, 0.27), cream = c(0.98, 0.91, 0.76)
            // Big round ears with cream insides.
            for s in [-1.0, 1.0] as [CGFloat] {
                g.fill(oval(s * 1.12, -0.5, 0.78, 0.9, r), with: .color(fur))
                g.stroke(oval(s * 1.12, -0.5, 0.78, 0.9, r), with: .color(c(0.5, 0.32, 0.16)), style: stroke(r * 0.07))
                g.fill(oval(s * 1.14, -0.48, 0.42, 0.55, r), with: .color(cream))
            }
            // Cream muzzle.
            var clipped = g
            clipped.clip(to: body)
            clipped.fill(oval(0, 0.42, 1.55, 1.05, r), with: .color(cream))
            // Green scarf.
            var scarf = Path()
            scarf.move(to: p(-1.1, 0.62, r))
            scarf.addQuadCurve(to: p(1.1, 0.62, r), control: p(0, 1.02, r))
            scarf.addLine(to: p(1.1, 0.95, r))
            scarf.addQuadCurve(to: p(-1.1, 0.95, r), control: p(0, 1.35, r))
            scarf.closeSubpath()
            clipped.fill(scarf, with: .color(c(0.36, 0.5, 0.2)))
            // Olive hat: dome, turned-up brim, band, big goggles.
            var dome = Path()
            dome.move(to: p(-1.0, -0.48, r))
            dome.addCurve(to: p(1.0, -0.48, r), control1: p(-1.1, -1.85, r), control2: p(1.1, -1.85, r))
            dome.closeSubpath()
            g.fill(Path(ellipseIn: CGRect(x: -r * 1.38, y: -r * 0.7, width: r * 2.76, height: r * 0.6)), with: .color(c(0.27, 0.35, 0.14)))
            g.fill(dome, with: .color(c(0.45, 0.55, 0.22)))
            g.fill(Path(roundedRect: CGRect(x: -r * 1.0, y: -r * 0.8, width: r * 2.0, height: r * 0.2), cornerRadius: r * 0.1), with: .color(c(0.55, 0.38, 0.2)))
            for s in [-1.0, 1.0] as [CGFloat] {
                g.fill(oval(s * 0.4, -1.12, 0.78, 0.78, r), with: .color(c(0.45, 0.3, 0.12)))
                g.fill(oval(s * 0.4, -1.12, 0.62, 0.62, r), with: .color(c(1, 0.8, 0.2)))
                g.fill(oval(s * 0.4, -1.12, 0.42, 0.42, r), with: .color(c(0.12, 0.14, 0.2)))
                g.fill(oval(s * 0.33, -1.2, 0.14, 0.14, r), with: .color(.white.opacity(0.9)))
            }

        // ------------------------------------------------------------ Ahri
        case .ahri:
            let hair = c(0.12, 0.09, 0.2), hairLight = c(0.34, 0.28, 0.5)
            // Tall black fox ears, pink inside with a white fluffy rim.
            for s in [-1.0, 1.0] as [CGFloat] {
                var ear = Path()
                ear.move(to: p(s * 1.05, -0.35, r))
                ear.addQuadCurve(to: p(s * 0.78, -2.15, r), control: p(s * 1.2, -1.3, r))
                ear.addQuadCurve(to: p(s * 0.1, -0.95, r), control: p(s * 0.3, -1.6, r))
                ear.closeSubpath()
                g.fill(ear, with: .color(hair))
                var inner = Path()
                inner.move(to: p(s * 0.86, -0.7, r))
                inner.addQuadCurve(to: p(s * 0.76, -1.7, r), control: p(s * 0.98, -1.2, r))
                inner.addQuadCurve(to: p(s * 0.3, -0.98, r), control: p(s * 0.45, -1.4, r))
                inner.closeSubpath()
                g.fill(inner, with: .color(c(1, 0.68, 0.78)))
                var fluff = Path()
                fluff.move(to: p(s * 0.88, -0.85, r))
                for q in [(0.8, -1.0), (0.9, -1.15), (0.78, -1.3), (0.84, -1.45)] as [(CGFloat, CGFloat)] { fluff.addLine(to: p(s * q.0, q.1, r)) }
                g.stroke(fluff, with: .color(.white), style: stroke(r * 0.1))
            }
            // Long dark hair: swept parting, side locks, and a pink-gold hair ornament.
            var mane = Path()
            mane.move(to: p(-1.16, 1.15, r))
            mane.addCurve(to: p(0, -1.34, r), control1: p(-1.45, -0.4, r), control2: p(-0.9, -1.36, r))
            mane.addCurve(to: p(1.16, 1.15, r), control1: p(0.9, -1.36, r), control2: p(1.45, -0.4, r))
            mane.addLine(to: p(0.92, 1.15, r))
            mane.addCurve(to: p(0.84, -0.1, r), control1: p(1.0, 0.6, r), control2: p(0.95, 0.2, r))
            mane.addQuadCurve(to: p(-0.1, -0.7, r), control: p(0.5, -0.7, r))
            mane.addQuadCurve(to: p(-0.84, -0.1, r), control: p(-0.5, -0.5, r))
            mane.addCurve(to: p(-0.92, 1.15, r), control1: p(-0.95, 0.2, r), control2: p(-1.0, 0.6, r))
            mane.closeSubpath()
            g.fill(mane, with: .color(hair))
            g.stroke(Path { $0.move(to: p(-0.3, -1.22, r)); $0.addQuadCurve(to: p(0.55, -0.85, r), control: p(0.3, -1.15, r)) }, with: .color(hairLight), style: stroke(r * 0.08))
            g.stroke(Path { $0.move(to: p(-1.05, 0.2, r)); $0.addQuadCurve(to: p(-1.0, 0.95, r), control: p(-1.12, 0.6, r)) }, with: .color(hairLight), style: stroke(r * 0.06))
            // Soft pink glow of her charm.
            g.fill(oval(0, 0.8, 0.5, 0.5, r), with: .color(c(1, 0.5, 0.75, 0.35)))
            g.fill(oval(0, 0.8, 0.28, 0.28, r), with: .color(c(1, 0.45, 0.68)))
            g.fill(oval(-0.04, 0.75, 0.09, 0.09, r), with: .color(.white.opacity(0.85)))

        // ------------------------------------------------------------ Jett
        case .jett:
            // Pale-blue scarf at the neck, then swept-back silver hair.
            var clipped = g
            clipped.clip(to: body)
            var scarf = Path()
            scarf.move(to: p(-1.1, 0.6, r))
            scarf.addQuadCurve(to: p(1.1, 0.6, r), control: p(0, 1.0, r))
            scarf.addLine(to: p(1.1, 0.95, r))
            scarf.addQuadCurve(to: p(-1.1, 0.95, r), control: p(0, 1.35, r))
            scarf.closeSubpath()
            clipped.fill(scarf, with: .color(c(0.62, 0.8, 0.95)))
            clipped.stroke(Path { $0.move(to: p(-1.1, 0.8, r)); $0.addQuadCurve(to: p(1.1, 0.8, r), control: p(0, 1.18, r)) }, with: .color(c(0.35, 0.55, 0.8)), style: stroke(r * 0.07))
            var hair = Path()
            hair.move(to: p(-1.08, 0.1, r))
            hair.addCurve(to: p(0.2, -1.4, r), control1: p(-1.35, -0.95, r), control2: p(-0.6, -1.45, r))
            hair.addCurve(to: p(1.08, 0.0, r), control1: p(0.9, -1.35, r), control2: p(1.14, -0.8, r))
            hair.addLine(to: p(0.95, -0.36, r))
            hair.addLine(to: p(0.72, -0.08, r))   // swept bang spikes
            hair.addLine(to: p(0.55, -0.5, r))
            hair.addLine(to: p(0.28, -0.12, r))
            hair.addLine(to: p(0.08, -0.55, r))
            hair.addLine(to: p(-0.2, -0.2, r))
            hair.addQuadCurve(to: p(-0.95, -0.2, r), control: p(-0.6, -0.62, r))
            hair.closeSubpath()
            g.fill(hair, with: .linearGradient(Gradient(colors: [c(0.99, 0.99, 1), c(0.72, 0.84, 0.97)]), startPoint: p(-1, -1.4, r), endPoint: p(1, 0, r)))
            g.stroke(hair, with: .color(c(0.45, 0.6, 0.82)), style: stroke(r * 0.07))
            g.stroke(Path { $0.move(to: p(-0.5, -1.18, r)); $0.addQuadCurve(to: p(0.9, -0.6, r), control: p(0.3, -1.2, r)) }, with: .color(c(0.45, 0.72, 1)), style: stroke(r * 0.1))

        // ------------------------------------------------------------ Phoenix
        case .phoenix:
            // Orange jacket collar.
            var clipped = g
            clipped.clip(to: body)
            var jacket = Path()
            jacket.move(to: p(-1.1, 0.55, r)); jacket.addQuadCurve(to: p(1.1, 0.55, r), control: p(0, 0.95, r))
            jacket.addLine(to: p(1.1, 1.1, r)); jacket.addLine(to: p(-1.1, 1.1, r)); jacket.closeSubpath()
            clipped.fill(jacket, with: .color(c(0.95, 0.42, 0.1)))
            clipped.stroke(Path { $0.move(to: p(-1.1, 0.55, r)); $0.addQuadCurve(to: p(1.1, 0.55, r), control: p(0, 0.95, r)) }, with: .color(c(1, 0.78, 0.25)), style: stroke(r * 0.14))
            // Flames licking up from his head.
            func flame(_ x: CGFloat, _ h: CGFloat, _ w: CGFloat, _ phase: CGFloat, _ col: Color) {
                let flick = sin(t * 7 + phase) * 0.12
                var f = Path()
                f.move(to: p(x - w, -1.05, r))
                f.addQuadCurve(to: p(x + flick * 1.5, -1.05 - h, r), control: p(x - w * 1.3, -1.05 - h * 0.45, r))
                f.addQuadCurve(to: p(x + w, -1.05, r), control: p(x + w * 1.2 + flick, -1.05 - h * 0.5, r))
                f.closeSubpath()
                g.fill(f, with: .color(col))
            }
            flame(-0.68, 0.85, 0.3, 0, c(1, 0.35, 0.08))
            flame(0.68, 0.8, 0.3, 2, c(1, 0.35, 0.08))
            flame(0, 1.2, 0.4, 1, c(1, 0.5, 0.1))
            flame(-0.3, 0.7, 0.2, 3, c(1, 0.78, 0.25))
            flame(0.3, 0.75, 0.2, 4, c(1, 0.78, 0.25))
            flame(0, 0.6, 0.18, 5, c(1, 0.95, 0.6))
            // Short black hair.
            var hair = Path()
            hair.move(to: p(-1.0, -0.2, r))
            hair.addCurve(to: p(1.0, -0.2, r), control1: p(-1.15, -1.5, r), control2: p(1.15, -1.5, r))
            hair.addQuadCurve(to: p(-1.0, -0.2, r), control: p(0, -0.62, r))
            g.fill(hair, with: .color(c(0.07, 0.06, 0.08)))

        // ------------------------------------------------------------ Pikachu
        case .pikachu:
            // Tall ears with black tips.
            for s in [-1.0, 1.0] as [CGFloat] {
                var ear = Path()
                ear.move(to: p(s * 0.32, -0.88, r))
                ear.addQuadCurve(to: p(s * 1.0, -2.15, r), control: p(s * 0.28, -1.65, r))
                ear.addQuadCurve(to: p(s * 0.98, -0.6, r), control: p(s * 1.2, -1.5, r))
                ear.closeSubpath()
                g.fill(ear, with: .color(c(1, 0.85, 0.2)))
                var tip = Path()
                tip.move(to: p(s * 0.66, -1.62, r))
                tip.addLine(to: p(s * 1.0, -2.15, r))
                tip.addQuadCurve(to: p(s * 1.1, -1.56, r), control: p(s * 1.2, -1.9, r))
                tip.closeSubpath()
                g.fill(tip, with: .color(c(0.1, 0.08, 0.06)))
                g.stroke(ear, with: .color(c(0.72, 0.52, 0.08)), style: stroke(r * 0.06))
            }
            // Two brown stripes on his forehead.
            for s in [-1.0, 1.0] as [CGFloat] {
                g.stroke(Path { $0.move(to: p(s * 0.28, -0.92, r)); $0.addLine(to: p(s * 0.42, -0.62, r)) }, with: .color(c(0.55, 0.33, 0.14)), style: stroke(r * 0.1))
            }

        default: break
        }
    }

    // MARK: Face layer (over the face)

    static func drawSkinFace(_ g: inout GraphicsContext, _ skin: BuddyAccessory, r: CGFloat, eyeY: CGFloat, eyeDX: CGFloat, look: CGFloat, closed: Bool) {
        func iris(_ col: Color, ring: Color? = nil) {
            guard !closed else { return }
            for s in [-1.0, 1.0] as [CGFloat] {
                let ex = s * eyeDX + look
                let w = r * 0.34, h = r * 0.42
                g.fill(Path(ellipseIn: CGRect(x: ex - w / 2, y: eyeY - h / 2, width: w, height: h)), with: .color(col))
                g.fill(Path(ellipseIn: CGRect(x: ex - w * 0.24, y: eyeY - h * 0.22, width: w * 0.48, height: h * 0.5)), with: .color(c(0.06, 0.05, 0.08)))
                g.fill(Path(ellipseIn: CGRect(x: ex - w * 0.02, y: eyeY - h * 0.34, width: w * 0.3, height: w * 0.3)), with: .color(.white))
                if let ring { g.stroke(Path(ellipseIn: CGRect(x: ex - w / 2, y: eyeY - h / 2, width: w, height: h)), with: .color(ring), style: stroke(r * 0.05)) }
            }
        }
        switch skin {
        case .ahri:
            iris(c(1, 0.78, 0.2))
            // Three whisker marks on each cheek.
            for s in [-1.0, 1.0] as [CGFloat] {
                for i in 0..<3 {
                    let y = r * (0.2 + CGFloat(i) * 0.13)
                    g.stroke(Path { $0.move(to: CGPoint(x: s * r * 0.62, y: y)); $0.addLine(to: CGPoint(x: s * r * 0.98, y: y + r * 0.06)) },
                             with: .color(c(0.75, 0.3, 0.38)), style: stroke(r * 0.045))
                }
            }
        case .jett:
            iris(c(0.55, 0.82, 1))
        case .teemo:
            iris(c(0.2, 0.15, 0.1))
        case .pikachu:
            // Big red cheek pouches and a tiny nose.
            for s in [-1.0, 1.0] as [CGFloat] {
                g.fill(Path(ellipseIn: CGRect(x: s * r * 0.72 - r * 0.24, y: r * 0.16, width: r * 0.48, height: r * 0.44)), with: .color(c(1, 0.2, 0.15)))
                g.fill(Path(ellipseIn: CGRect(x: s * r * 0.62 - r * 0.08, y: r * 0.24, width: r * 0.14, height: r * 0.12)), with: .color(.white.opacity(0.35)))
            }
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.05, y: r * 0.04, width: r * 0.1, height: r * 0.07)), with: .color(c(0.1, 0.07, 0.05)))
        case .phoenix:
            iris(c(0.25, 0.16, 0.1))
        default: break
        }
    }
}

// MARK: - Character abilities
//
// Each outfit has a signature move he performs now and then (and when poked).
// Drawn in body space with +x pointing the way he faces.

extension BuddyAccessory {
    /// How long the signature move lasts, in seconds (0 = none).
    var abilityDuration: TimeInterval {
        switch self {
        case .teemo: 3.0
        case .ahri: 3.1
        case .jett: 2.4
        case .phoenix: 3.8
        case .pikachu: 2.9
        default: 0
        }
    }
}

private func heartPath(_ cx: CGFloat, _ cy: CGFloat, _ s: CGFloat) -> Path {
    var h = Path()
    h.move(to: CGPoint(x: cx, y: cy + s * 0.9))
    h.addCurve(to: CGPoint(x: cx - s, y: cy - s * 0.15), control1: CGPoint(x: cx - s * 0.25, y: cy + s * 0.55), control2: CGPoint(x: cx - s, y: cy + s * 0.3))
    h.addCurve(to: CGPoint(x: cx, y: cy - s * 0.45), control1: CGPoint(x: cx - s, y: cy - s * 0.8), control2: CGPoint(x: cx - s * 0.2, y: cy - s * 0.85))
    h.addCurve(to: CGPoint(x: cx + s, y: cy - s * 0.15), control1: CGPoint(x: cx + s * 0.2, y: cy - s * 0.85), control2: CGPoint(x: cx + s, y: cy - s * 0.8))
    h.addCurve(to: CGPoint(x: cx, y: cy + s * 0.9), control1: CGPoint(x: cx + s, y: cy + s * 0.3), control2: CGPoint(x: cx + s * 0.25, y: cy + s * 0.55))
    h.closeSubpath()
    return h
}

private func clamp01(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }

extension BuddyPainter {
    /// Where his hands go during the move (nil = leave the default arm).
    static func abilityHand(skin: BuddyAccessory, side: CGFloat, tt: TimeInterval, r: CGFloat) -> CGPoint? {
        let t = CGFloat(tt)
        switch skin {
        case .teemo:
            // Both hands steady the blowgun.
            return side > 0 ? CGPoint(x: r * 1.55, y: -r * 0.45) : CGPoint(x: r * 0.5, y: r * 0.15)
        case .ahri:
            if side < 0 { return nil }
            if t < 1.55 { return CGPoint(x: r * 1.7, y: -r * (0.5 + 0.12 * sin(t * 6))) }
            return CGPoint(x: r * 0.7, y: r * 0.18)   // hand to the lips for the kiss
        case .jett:
            if side < 0 { return CGPoint(x: -r * 1.2, y: r * 0.2) }
            let ph = ((t - 0.3) / 0.25).truncatingRemainder(dividingBy: 1)
            let wind = t < 0.3 ? 0 : (t < 1.1 ? ph : 1)
            let k = wind < 0.55 ? wind / 0.55 : 1 - (wind - 0.55) / 0.45
            return CGPoint(x: r * (0.9 + 1.0 * (1 - k)), y: -r * (0.2 + 1.0 * k))
        case .phoenix:
            if t < 2.6 { return CGPoint(x: side * r * 1.25, y: -r * (0.2 + 0.3 * sin(t * 8 + (side > 0 ? 0 : .pi)))) }
            return side > 0 ? CGPoint(x: r * 1.9, y: -r * 0.5) : nil
        case .pikachu:
            return CGPoint(x: side * r * 1.5, y: -r * 0.2 + (t < 1 ? CGFloat(sin(t * 40)) * r * 0.08 : 0))
        default: return nil
        }
    }

    static func drawAbility(_ g: inout GraphicsContext, _ skin: BuddyAccessory, r: CGFloat, tt: TimeInterval, time: TimeInterval) {
        let t = CGFloat(tt)
        func fade(_ a: CGFloat, _ b: CGFloat) -> Double { Double(clamp01((t - a) / 0.12) * (1 - clamp01((t - b) / 0.25))) }

        switch skin {
        // ------------------------------------------------ Teemo: blowgun dart + Noxious Trap
        case .teemo:
            // Bamboo blowgun.
            var gun = g
            gun.translateBy(x: r * 1.0, y: -r * 0.1)
            gun.rotate(by: .radians(-0.22))
            let len = r * 2.1
            gun.fill(Path(roundedRect: CGRect(x: 0, y: -r * 0.13, width: len, height: r * 0.26), cornerRadius: r * 0.1), with: .color(c(0.62, 0.74, 0.3)))
            gun.stroke(Path(roundedRect: CGRect(x: 0, y: -r * 0.13, width: len, height: r * 0.26), cornerRadius: r * 0.1), with: .color(c(0.3, 0.42, 0.12)), style: stroke(r * 0.05))
            for n in [0.55, 1.2, 1.8] as [CGFloat] {
                gun.stroke(Path { $0.move(to: CGPoint(x: n * r, y: -r * 0.13)); $0.addLine(to: CGPoint(x: n * r, y: r * 0.13)) }, with: .color(c(0.3, 0.42, 0.12)), style: stroke(r * 0.05))
            }
            // Dart.
            if t > 0.55 {
                let k = clamp01((t - 0.55) / 0.5)
                let x = r * (3.0 + 6.0 * k), y = -r * (0.62 - 0.5 * k * k)
                g.stroke(Path { $0.move(to: CGPoint(x: x - r * 1.2 * k, y: y)); $0.addLine(to: CGPoint(x: x, y: y)) }, with: .color(c(0.5, 0.95, 0.3, 0.5 * Double(1 - k))), style: stroke(r * 0.14))
                var dart = Path()
                dart.move(to: CGPoint(x: x + r * 0.3, y: y)); dart.addLine(to: CGPoint(x: x - r * 0.18, y: y - r * 0.08)); dart.addLine(to: CGPoint(x: x - r * 0.18, y: y + r * 0.08)); dart.closeSubpath()
                if k < 1 { g.fill(dart, with: .color(c(0.45, 0.9, 0.25))) }
            }
            // Noxious Trap: a spotted mushroom pops up and puffs green gas.
            if t > 1.05 {
                let k = clamp01((t - 1.05) / 0.25)
                let mx = r * 9.0, gy = r * 1.5
                var mc = g
                mc.translateBy(x: mx, y: gy)
                mc.scaleBy(x: k, y: k)
                mc.fill(Path(roundedRect: CGRect(x: -r * 0.14, y: -r * 0.5, width: r * 0.28, height: r * 0.5), cornerRadius: r * 0.08), with: .color(c(0.95, 0.9, 0.78)))
                var cap = Path()
                cap.addArc(center: CGPoint(x: 0, y: -r * 0.5), radius: r * 0.62, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                cap.closeSubpath()
                mc.fill(cap, with: .color(c(0.55, 0.3, 0.75)))
                for d in [(-0.3, -0.75), (0.25, -0.85), (0.0, -0.6)] as [(CGFloat, CGFloat)] {
                    mc.fill(Path(ellipseIn: CGRect(x: d.0 * r - r * 0.09, y: d.1 * r - r * 0.09, width: r * 0.18, height: r * 0.18)), with: .color(c(0.95, 0.85, 1)))
                }
                for i in 0..<5 {
                    let ph = (t - 1.3 + CGFloat(i) * 0.2).truncatingRemainder(dividingBy: 1)
                    if t > 1.3, ph >= 0 {
                        let a = Double(i) * 1.26
                        let px = mx + CGFloat(cos(a)) * r * (0.3 + ph * 1.2), py = gy - r * (0.6 + ph * 1.2) + CGFloat(sin(a)) * r * 0.3
                        g.fill(Path(ellipseIn: CGRect(x: px - r * (0.25 + ph * 0.35), y: py - r * (0.25 + ph * 0.35), width: r * (0.5 + ph * 0.7), height: r * (0.5 + ph * 0.7))),
                               with: .color(c(0.45, 0.9, 0.3, 0.55 * Double(1 - ph))))
                    }
                }
            }

        // ------------------------------------------------ Ahri: Orb of Deception, then Charm
        case .ahri:
            if t > 0.2 && t < 1.7 {
                let k = clamp01((t - 0.2) / 1.4)
                let out = CGFloat(sin(k * .pi))
                let x = r * (1.9 + 6.0 * out), y = -r * 0.45 + CGFloat(sin(k * 14)) * r * 0.12
                g.fill(Path(ellipseIn: CGRect(x: x - r * 0.75, y: y - r * 0.75, width: r * 1.5, height: r * 1.5)), with: .color(c(0.55, 0.85, 1, 0.22)))
                g.fill(Path(ellipseIn: CGRect(x: x - r * 0.42, y: y - r * 0.42, width: r * 0.84, height: r * 0.84)), with: .color(c(0.75, 0.93, 1, 0.9)))
                g.fill(Path(ellipseIn: CGRect(x: x - r * 0.2, y: y - r * 0.2, width: r * 0.4, height: r * 0.4)), with: .color(.white))
                for i in 0..<3 {
                    let a = Double(time) * 5 + Double(i) * 2.1
                    let sx = x + CGFloat(cos(a)) * r * 0.65, sy = y + CGFloat(sin(a)) * r * 0.35
                    g.fill(Path(ellipseIn: CGRect(x: sx - r * 0.07, y: sy - r * 0.07, width: r * 0.14, height: r * 0.14)), with: .color(c(0.85, 0.7, 1, 0.9)))
                }
            }
            if t > 1.65 {
                let k = clamp01((t - 1.65) / 1.2)
                let x = r * (0.9 + 7.5 * k), y = r * 0.15 - r * 0.9 * CGFloat(sin(k * .pi))
                let a = Double(1 - clamp01((k - 0.7) / 0.3))
                for i in 1...4 {   // sparkle trail
                    let tx = x - r * CGFloat(i) * 0.55, ty = y + CGFloat(sin(Double(time) * 10 + Double(i))) * r * 0.15
                    g.fill(Path(ellipseIn: CGRect(x: tx - r * 0.06, y: ty - r * 0.06, width: r * 0.12, height: r * 0.12)), with: .color(c(1, 0.7, 0.85, a * Double(0.8 - 0.15 * CGFloat(i)))))
                }
                let s = r * (0.28 + 0.26 * k)
                g.fill(heartPath(x, y, s * 1.5), with: .color(c(1, 0.35, 0.6, a * 0.28)))
                g.fill(heartPath(x, y, s), with: .color(c(1, 0.4, 0.65, a)))
                g.fill(heartPath(x - s * 0.25, y - s * 0.3, s * 0.25), with: .color(.white.opacity(0.7 * a)))
            }

        // ------------------------------------------------ Jett: Blade Storm kunai
        case .jett:
            // Wind streaks around her at the start.
            if t < 0.5 {
                for i in 0..<3 {
                    let y = -r * (0.9 - Double(i) * 0.7)
                    g.stroke(Path { $0.move(to: CGPoint(x: -r * 1.6, y: CGFloat(y))); $0.addQuadCurve(to: CGPoint(x: r * 1.7, y: CGFloat(y)), control: CGPoint(x: 0, y: CGFloat(y) - r * 0.4)) },
                             with: .color(c(0.7, 0.88, 1, Double(0.5 - t))), style: stroke(r * 0.06))
                }
            }
            for i in 0..<3 {
                let start = 0.3 + CGFloat(i) * 0.25
                let k = (t - start) / 0.55
                guard k > 0, k < 1.05 else { continue }
                let kk = clamp01(k)
                let x = r * (1.8 + 7.5 * kk), y = -r * (0.4 - CGFloat(i - 1) * 0.28)
                let alpha = Double(1 - clamp01((kk - 0.85) / 0.15))
                g.stroke(Path { $0.move(to: CGPoint(x: x - r * 2.0 * kk, y: y)); $0.addLine(to: CGPoint(x: x, y: y)) }, with: .color(c(0.65, 0.85, 1, 0.5 * alpha)), style: stroke(r * 0.09))
                var kn = g
                kn.translateBy(x: x, y: y)
                kn.rotate(by: .radians(Double(kk) * 14))
                var blade = Path()
                blade.move(to: CGPoint(x: r * 0.55, y: 0)); blade.addLine(to: CGPoint(x: 0, y: -r * 0.17)); blade.addLine(to: CGPoint(x: -r * 0.25, y: 0)); blade.addLine(to: CGPoint(x: 0, y: r * 0.17)); blade.closeSubpath()
                kn.fill(blade, with: .color(c(0.88, 0.93, 0.98, alpha)))
                kn.stroke(blade, with: .color(c(0.3, 0.38, 0.5, alpha)), style: stroke(r * 0.05))
                kn.stroke(Path(ellipseIn: CGRect(x: -r * 0.52, y: -r * 0.13, width: r * 0.27, height: r * 0.26)), with: .color(c(0.3, 0.38, 0.5, alpha)), style: stroke(r * 0.06))
            }

        // ------------------------------------------------ Phoenix: plays with fire
        case .phoenix:
            func fireball(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat, trail: CGPoint? = nil) {
                let fl = 1 + 0.12 * CGFloat(sin(Double(time) * 25 + Double(x)))
                if let trail {
                    var tail = Path()
                    tail.move(to: CGPoint(x: x, y: y - s * 0.7)); tail.addLine(to: CGPoint(x: x + trail.x, y: y + trail.y)); tail.addLine(to: CGPoint(x: x, y: y + s * 0.7)); tail.closeSubpath()
                    g.fill(tail, with: .color(c(1, 0.45, 0.1, 0.6)))
                }
                g.fill(Path(ellipseIn: CGRect(x: x - s * 1.45 * fl, y: y - s * 1.45 * fl, width: s * 2.9 * fl, height: s * 2.9 * fl)), with: .color(c(1, 0.4, 0.05, 0.3)))
                g.fill(Path(ellipseIn: CGRect(x: x - s * fl, y: y - s * fl, width: s * 2 * fl, height: s * 2 * fl)), with: .color(c(1, 0.45, 0.08)))
                g.fill(Path(ellipseIn: CGRect(x: x - s * 0.62, y: y - s * 0.62, width: s * 1.24, height: s * 1.24)), with: .color(c(1, 0.8, 0.25)))
                g.fill(Path(ellipseIn: CGRect(x: x - s * 0.3, y: y - s * 0.3, width: s * 0.6, height: s * 0.6)), with: .color(c(1, 0.97, 0.7)))
            }
            let juggle = clamp01((2.7 - t) / 0.01)   // 1 while juggling
            if t < 2.7 {
                // Two fireballs chase each other in a loop in front of him.
                let ramp = clamp01(t / 0.35)
                for i in 0..<2 {
                    let a = Double(t) * 6.5 + Double(i) * .pi
                    fireball(r * (2.0 + 0.95 * CGFloat(cos(a))), -r * (0.2 + 0.9 * CGFloat(sin(a))), r * 0.3 * ramp)
                }
                _ = juggle
            } else {
                // One is hurled forward and bursts; the other fizzles into sparks.
                let k = clamp01((t - 2.7) / 0.55)
                if k < 1 {
                    let x = r * (1.9 + 7.0 * k), y = -r * (0.2 + 0.5 * CGFloat(sin(k * .pi)))
                    fireball(x, y, r * 0.34, trail: CGPoint(x: -r * 1.4, y: 0))
                } else {
                    let b = clamp01((t - 3.25) / 0.55)
                    for i in 0..<9 {
                        let a = Double(i) / 9 * 2 * .pi
                        let d = r * (0.3 + 1.5 * b)
                        let px = r * 8.9 + CGFloat(cos(a)) * d, py = -r * 0.5 + CGFloat(sin(a)) * d * 0.8
                        g.fill(Path(ellipseIn: CGRect(x: px - r * 0.12, y: py - r * 0.12, width: r * 0.24, height: r * 0.24)),
                               with: .color(c(1, i % 2 == 0 ? 0.6 : 0.3, 0.1, Double(1 - b))))
                    }
                }
            }

        // ------------------------------------------------ Pikachu: Thunderbolt
        case .pikachu:
            func zigzag(_ from: CGPoint, _ to: CGPoint, segs: Int, jitter: CGFloat, seed: Int) -> Path {
                var path = Path(); path.move(to: from)
                for i in 1..<segs {
                    let f = CGFloat(i) / CGFloat(segs)
                    let n = CGFloat(sin(Double(seed * 31 + i * 17) * 12.9898))   // stable pseudo-random per seed
                    path.addLine(to: CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f + n * jitter))
                }
                path.addLine(to: to)
                return path
            }
            let tick = Int(time * 14)
            // Charging: little arcs crackle around his body, cheeks flash.
            if t < 1.4 {
                let power = min(1, t / 0.6)
                for i in 0..<6 {
                    let a = Double(i) / 6 * 2 * .pi + Double(tick) * 0.4
                    let from = CGPoint(x: CGFloat(cos(a)) * r * 1.15, y: CGFloat(sin(a)) * r * 1.1)
                    let to = CGPoint(x: CGFloat(cos(a + 0.25)) * r * 1.9, y: CGFloat(sin(a + 0.25)) * r * 1.8)
                    let path = zigzag(from, to, segs: 4, jitter: r * 0.22, seed: tick + i)
                    g.stroke(path, with: .color(c(1, 0.95, 0.4, 0.45 * Double(power))), style: stroke(r * 0.2))
                    g.stroke(path, with: .color(c(1, 1, 0.85, Double(power))), style: stroke(r * 0.07))
                }
            }
            // Thunderbolt: a thick jagged bolt shoots forward with a flash at the end.
            if t > 1.2 && t < 2.3 {
                let k = clamp01((t - 1.2) / 0.18)
                let end = CGPoint(x: r * (1.5 + 7.5 * k), y: -r * 0.1)
                let flicker = (tick % 2 == 0)
                for j in 0..<2 {
                    let path = zigzag(CGPoint(x: r * 1.3, y: r * 0.15), end, segs: 9, jitter: r * 0.55, seed: tick + j * 5)
                    g.stroke(path, with: .color(c(1, 0.9, 0.2, flicker ? 0.5 : 0.3)), style: stroke(r * (0.36 - 0.1 * CGFloat(j))))
                    g.stroke(path, with: .color(c(1, 1, 0.9)), style: stroke(r * 0.1))
                }
                if k >= 1 {
                    let s = r * (1.0 + 0.5 * CGFloat(sin(Double(time) * 30)))
                    g.fill(Path(ellipseIn: CGRect(x: end.x - s, y: end.y - s, width: s * 2, height: s * 2)), with: .color(c(1, 0.95, 0.4, 0.45)))
                    g.fill(Path(ellipseIn: CGRect(x: end.x - s * 0.45, y: end.y - s * 0.45, width: s * 0.9, height: s * 0.9)), with: .color(.white.opacity(0.9)))
                }
            }
        default: break
        }
    }
}
