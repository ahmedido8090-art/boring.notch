//
//  BuddyView.swift
//  boringNotch
//
//  Draws the buddy — a cute round Brotato-style potato with two little arms
//  and legs — and hosts him around the closed notch.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Colour helpers

enum BuddyColor {
    static func color(hex: String) -> NSColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return NSColor(srgbRed: 0.79, green: 0.6, blue: 0.36, alpha: 1) }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    static func darker(_ c: NSColor, by f: CGFloat) -> NSColor {
        let s = c.usingColorSpace(.sRGB) ?? c
        return NSColor(srgbRed: s.redComponent * (1 - f), green: s.greenComponent * (1 - f), blue: s.blueComponent * (1 - f), alpha: 1)
    }

    static func lighter(_ c: NSColor, by f: CGFloat) -> NSColor {
        let s = c.usingColorSpace(.sRGB) ?? c
        return NSColor(srgbRed: s.redComponent + (1 - s.redComponent) * f, green: s.greenComponent + (1 - s.greenComponent) * f, blue: s.blueComponent + (1 - s.blueComponent) * f, alpha: 1)
    }
}

enum BuddyAccessory: String, CaseIterable, Identifiable {
    case none, headband, cap, bow, crown, sprout
    // Game-inspired outfits (see BuddySkins.swift)
    case teemo, ahri, jett, phoenix, pikachu
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: String(localized: "None")
        case .headband: String(localized: "Headband")
        case .cap: String(localized: "Cap")
        case .bow: String(localized: "Bow")
        case .crown: String(localized: "Crown")
        case .sprout: String(localized: "Sprout")
        case .teemo: String(localized: "Scout (Teemo-style)")
        case .ahri: String(localized: "Fox spirit (Ahri-style)")
        case .jett: String(localized: "Wind swoosh (Jett-style)")
        case .phoenix: String(localized: "Flame crest (Phoenix-style)")
        case .pikachu: String(localized: "Electric mouse ears")
        }
    }
    /// Which game an outfit nods to (for the picker's sections).
    var game: String? {
        switch self {
        case .teemo, .ahri: "League of Legends"
        case .jett, .phoenix: "Valorant"
        case .pikachu: "Classic games"
        default: nil
        }
    }
    static var basics: [BuddyAccessory] { allCases.filter { $0.game == nil } }
    static func outfits(for game: String) -> [BuddyAccessory] { allCases.filter { $0.game == game } }
    static let games = ["League of Legends", "Valorant", "Classic games"]
}

// MARK: - Drawing

enum BuddyPainter {
    /// Draws him with his body centre at `center` in the context's space.
    static func draw(
        _ ctx: inout GraphicsContext,
        brain: BuddyBrain,
        center: CGPoint,
        r: CGFloat,
        body: NSColor,
        accessory: BuddyAccessory,
        time: TimeInterval,
        edgeY: CGFloat?
    ) {
        let body = accessory.bodyOverride ?? body
        let outline = Color(nsColor: BuddyColor.darker(body, by: 0.45))
        let fill = Color(nsColor: body)
        let belly = Color(nsColor: BuddyColor.lighter(body, by: 0.32))
        let lw = max(1.1, r * 0.17)
        let pose = brain.pose
        let hang = brain.hangBlend > 0.5 || pose == .hang
        let dancing = pose == .dance

        // Body bob / sway.
        var bob: CGFloat = 0
        var sway: CGFloat = 0
        var squash: CGFloat = 1
        switch pose {
        case .walk: bob = -abs(sin(brain.walkPhase)) * r * 0.16
        case .dance:
            let beat = max(CGFloat(NotchPulse.shared.breath), 0.45 + 0.45 * CGFloat(sin(time * 8)))
            bob = -beat * r * 0.28
            sway = CGFloat(sin(time * 6)) * r * 0.16
            squash = 1 - beat * 0.06
        case .hang: sway = CGFloat(sin(time * 1.6)) * r * 0.12
        case .sleep: bob = CGFloat(sin(time * 1.6)) * r * 0.04; squash = 0.92
        case .stand, .peek, .wave, .read: bob = CGFloat(sin(time * 2.2)) * r * 0.03
        case .code: bob = CGFloat(sin(time * 3.1)) * r * 0.025
        case .ball: bob = -abs(CGFloat(sin(time * 5))) * r * 0.18
        case .eat: bob = abs(CGFloat(sin(time * 7))) * r * 0.04
        case .stretch:
            let k = CGFloat(sin(min(max((time - brain.poseStart) / 2.6, 0), 1) * .pi))
            squash = 1 + k * 0.12
        case .held: sway = CGFloat(sin(time * 4)) * r * 0.1
        case .cheer: bob = -abs(CGFloat(sin(time * 10))) * r * 0.1
        default: break
        }
        var c = CGPoint(x: center.x + sway, y: center.y + bob)
        let sleeping = pose == .sleep
        if sleeping { c.y += r * 0.5 }
        c.y -= brain.lift

        var g = ctx
        g.translateBy(x: c.x, y: c.y)
        g.scaleBy(x: brain.facing < 0 ? -1 : 1, y: 1)

        let lean: CGFloat = pose == .peek ? 0.12 : 0
        g.rotate(by: .radians(Double(lean * (brain.facing < 0 ? -1 : 1))))
        if sleeping { g.rotate(by: .degrees(90)) }
        if pose == .spin {
            let p = min(max((time - brain.poseStart) / 1.15, 0), 1)
            g.scaleBy(x: max(0.08, abs(CGFloat(cos(p * 2 * .pi)))), y: 1)
        }

        // Bed under a sleeping buddy (drawn before him).
        if sleeping {
            let dir = brain.facing < 0 ? -1.0 : 1.0
            let wood = Color(red: 0.55, green: 0.36, blue: 0.2)
            let top = c.y + r * 0.98
            ctx.fill(Path(roundedRect: CGRect(x: c.x - r * 2.5, y: top - r * 0.05, width: r * 5, height: r * 0.5), cornerRadius: r * 0.2), with: .color(Color(red: 0.36, green: 0.5, blue: 0.85)))
            ctx.fill(Path(roundedRect: CGRect(x: c.x - r * 2.5, y: top + r * 0.35, width: r * 0.22, height: r * 0.55), cornerRadius: 1), with: .color(wood))
            ctx.fill(Path(roundedRect: CGRect(x: c.x + r * 2.28, y: top + r * 0.35, width: r * 0.22, height: r * 0.55), cornerRadius: 1), with: .color(wood))
            let headboardX = dir > 0 ? c.x + r * 2.3 : c.x - r * 2.5
            ctx.fill(Path(roundedRect: CGRect(x: headboardX, y: top - r * 1.0, width: r * 0.2, height: r * 1.5), cornerRadius: r * 0.1), with: .color(wood))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x + dir * r * 1.3 - r * 0.45, y: top - r * 0.38, width: r * 0.9, height: r * 0.42)), with: .color(.white.opacity(0.9)))
        }

        // Hanging: the hands are anchored on the edge, arms stretched up to it.
        let handTopY: CGFloat? = {
            guard hang, let edgeY else { return nil }
            return edgeY - c.y
        }()

        // ---- Character outfits: the layer behind him (tails, braids, ponytails)
        if !sleeping && accessory.isCharacter { drawSkinBack(&g, accessory, r: r, time: time) }

        // ---- Legs
        func leg(_ side: CGFloat) {
            let hip = CGPoint(x: side * r * 0.42, y: r * 0.78)
            var foot = CGPoint(x: side * r * 0.5, y: r * 1.62)
            switch pose {
            case .walk:
                let s = CGFloat(sin(brain.walkPhase + (side > 0 ? 0 : .pi)))
                foot = CGPoint(x: side * r * 0.25 + s * r * 0.55, y: r * 1.62 - max(0, s) * r * 0.32)
            case .hang:
                foot = CGPoint(x: side * r * 0.45 + CGFloat(sin(time * 1.6 + (side > 0 ? 0 : 1.4))) * r * 0.28, y: r * 1.58)
            case .dance:
                let s = CGFloat(sin(time * 9 + (side > 0 ? 0 : .pi)))
                foot = CGPoint(x: side * r * 0.55, y: r * 1.62 - max(0, s) * r * 0.5)
            case .jump, .gasp:
                foot = CGPoint(x: side * r * 0.7, y: r * 1.4)
            case .sleep:
                foot = CGPoint(x: side * r * 0.3, y: r * 1.5)
            case .sit, .fish:
                foot = CGPoint(x: side * r * 0.42 + CGFloat(sin(time * 2.6 + (side > 0 ? 0 : 1.3))) * r * 0.3, y: r * 1.62)
            case .ball:
                let s = CGFloat(sin(time * 5 + (side > 0 ? 0 : .pi)))
                foot = CGPoint(x: side * r * 0.5, y: r * 1.62 - max(0, s) * r * 0.25)
            case .held:
                foot = CGPoint(x: side * r * 0.45 + CGFloat(sin(time * 7 + (side > 0 ? 0 : 1.6))) * r * 0.4, y: r * 1.6)
            case .cheer:
                let s = CGFloat(sin(time * 10 + (side > 0 ? 0 : .pi)))
                foot = CGPoint(x: side * r * 0.6, y: r * 1.62 - max(0, s) * r * 0.4)
            case .spin, .stretch:
                foot = CGPoint(x: side * r * 0.45, y: r * 1.62)
            default: break
            }
            var p = Path()
            p.move(to: hip)
            p.addLine(to: foot)
            g.stroke(p, with: .color(outline), style: StrokeStyle(lineWidth: lw, lineCap: .round))
            g.fill(Path(ellipseIn: CGRect(x: foot.x - r * 0.24, y: foot.y - r * 0.16, width: r * 0.48, height: r * 0.34)), with: .color(outline))
        }
        leg(-1); leg(1)

        // ---- Arms (behind the body edge, in front of legs)
        func arm(_ side: CGFloat) {
            let shoulder = CGPoint(x: side * r * 0.92, y: r * 0.05)
            var hand = CGPoint(x: side * r * 1.5, y: r * 0.62)
            switch pose {
            case .walk:
                let s = CGFloat(sin(brain.walkPhase + (side > 0 ? .pi : 0)))
                hand = CGPoint(x: side * r * 1.25 + s * r * 0.2, y: r * 0.55 + s * r * 0.35)
            case .wave:
                if side > 0 {
                    hand = CGPoint(x: r * 1.35 + CGFloat(sin(time * 12)) * r * 0.3, y: -r * 1.15)
                }
            case .dance:
                let s = CGFloat(sin(time * 9 + (side > 0 ? 0 : .pi)))
                hand = CGPoint(x: side * r * (1.35 + 0.15 * s), y: -r * (0.7 + 0.4 * s))
            case .jump, .gasp:
                hand = CGPoint(x: side * r * 1.6, y: -r * 0.55)
            case .sleep:
                hand = CGPoint(x: side * r * 0.9, y: r * 0.95)
            case .hang:
                if let top = handTopY { hand = CGPoint(x: side * r * 0.62, y: top) }
            case .ball:
                let s = CGFloat(sin(time * 5 + (side > 0 ? 0 : .pi)))
                hand = CGPoint(x: side * r * 1.2, y: -r * (0.9 + 0.3 * max(0, s)))
            case .eat:
                if side > 0 { hand = CGPoint(x: r * 0.55, y: r * 0.28 + CGFloat(sin(time * 7)) * r * 0.05) }
            case .stretch:
                hand = CGPoint(x: side * r * 0.85, y: -r * 1.55)
            case .held:
                hand = CGPoint(x: side * r * 0.7, y: -r * 1.6)
            case .cheer:
                let s = CGFloat(sin(time * 10 + (side > 0 ? 0 : .pi)))
                hand = CGPoint(x: side * r * (1.3 + 0.15 * s), y: -r * (1.2 + 0.25 * s))
            case .spin:
                hand = CGPoint(x: side * r * 1.6, y: -r * 0.2)
            case .ability:
                if let h = abilityHand(skin: accessory, side: side, tt: time - brain.poseStart, r: r) { hand = h }
            case .read:
                hand = CGPoint(x: side * r * 0.7, y: r * 0.72)
            case .code:
                let tap = max(0, CGFloat(sin(time * 13 + (side > 0 ? 0 : 2.1)))) * r * 0.14
                hand = CGPoint(x: side * r * 0.55, y: r * 1.12 - tap)
            case .sit:
                hand = CGPoint(x: side * r * 1.2, y: r * 0.95)
            case .fish:
                if side > 0 { hand = CGPoint(x: r * 1.15, y: r * 0.2) } else { hand = CGPoint(x: -r * 1.1, y: r * 0.9) }
            default: break
            }
            var p = Path()
            p.move(to: shoulder)
            p.addQuadCurve(to: hand, control: CGPoint(x: (shoulder.x + hand.x) / 2 + side * r * 0.12, y: (shoulder.y + hand.y) / 2))
            g.stroke(p, with: .color(outline), style: StrokeStyle(lineWidth: lw, lineCap: .round))
            g.fill(Path(ellipseIn: CGRect(x: hand.x - r * 0.24, y: hand.y - r * 0.24, width: r * 0.48, height: r * 0.48)), with: .color(outline))
        }
        arm(-1); arm(1)

        // ---- Body
        let bodyRect = CGRect(x: -r * 1.04, y: -r * 0.97 * squash, width: r * 2.08, height: r * 1.94 * squash)
        let bodyPath = Path(ellipseIn: bodyRect)
        g.fill(bodyPath, with: .color(fill))
        // Belly sheen
        g.fill(Path(ellipseIn: CGRect(x: -r * 0.62, y: -r * 0.05, width: r * 1.24, height: r * 0.86)), with: .color(belly.opacity(0.55)))
        g.stroke(bodyPath, with: .color(outline), style: StrokeStyle(lineWidth: lw * 0.9))

        // ---- Accessory (under the face so it never covers the eyes)
        if sleeping {
            drawNightcap(&g, r: r)
        } else {
            drawAccessory(&g, accessory, r: r, outline: outline, body: body, time: time)
        }

        // ---- Face
        let eyeY = -r * 0.12
        let eyeDX = r * 0.4
        let blinkPhase = time.truncatingRemainder(dividingBy: 3.7)
        let blinking = blinkPhase > 3.55
        let closed = pose == .sleep || pose == .stretch || blinking || pose == .dance && Int(time * 2) % 3 == 0
        let look: CGFloat = brain.lookAtCenter ? (brain.facing * 0.14 * r) : 0
        for side in [-1.0, 1.0] as [CGFloat] {
            let ex = side * eyeDX + look
            if closed {
                var p = Path()
                p.addArc(center: CGPoint(x: ex, y: eyeY), radius: r * 0.17, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
                g.stroke(p, with: .color(outline), style: StrokeStyle(lineWidth: lw * 0.85, lineCap: .round))
            } else {
                let big = (pose == .gasp || pose == .held) ? 1.25 : 1.0
                let eyeW = r * 0.3 * big, eyeH = r * 0.38 * big
                g.fill(Path(ellipseIn: CGRect(x: ex - eyeW / 2, y: eyeY - eyeH / 2, width: eyeW, height: eyeH)), with: .color(Color(white: 0.08)))
                g.fill(Path(ellipseIn: CGRect(x: ex - eyeW * 0.05, y: eyeY - eyeH * 0.32, width: eyeW * 0.38, height: eyeW * 0.38)), with: .color(.white))
            }
        }
        // Cheeks
        for side in [-1.0, 1.0] as [CGFloat] {
            g.fill(Path(ellipseIn: CGRect(x: side * r * 0.66 - r * 0.15, y: r * 0.2, width: r * 0.3, height: r * 0.2)), with: .color(Color(red: 1, green: 0.45, blue: 0.5).opacity(0.5)))
        }
        // Mouth
        var mouth = Path()
        if pose == .gasp || pose == .jump || pose == .held {
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.1, y: r * 0.3, width: r * 0.2, height: r * 0.26)), with: .color(Color(white: 0.1)))
        } else if dancing || pose == .wave || pose == .cheer {
            mouth.addArc(center: CGPoint(x: 0, y: r * 0.28), radius: r * 0.24, startAngle: .degrees(10), endAngle: .degrees(170), clockwise: false)
            g.fill(mouth, with: .color(Color(white: 0.1)))
        } else if pose == .sleep {
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.07, y: r * 0.3, width: r * 0.14, height: r * 0.12)), with: .color(outline.opacity(0.7)))
        } else if pose == .stretch {
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.17, y: r * 0.22, width: r * 0.34, height: r * 0.42)), with: .color(Color(white: 0.1)))
        } else if pose == .eat {
            let open = sin(time * 7) > 0
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.12, y: r * 0.3, width: r * 0.24, height: open ? r * 0.26 : r * 0.1)), with: .color(Color(white: 0.1)))
        } else {
            mouth.addArc(center: CGPoint(x: 0, y: r * 0.22), radius: r * 0.2, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false)
            g.stroke(mouth, with: .color(outline), style: StrokeStyle(lineWidth: lw * 0.75, lineCap: .round))
        }

        if !sleeping && accessory.isCharacter {
            drawSkinFace(&g, accessory, r: r, eyeY: eyeY, eyeDX: eyeDX, look: look, closed: closed)
        }

        // ---- Props
        switch pose {
        case .ability:
            drawAbility(&g, accessory, r: r, tt: time - brain.poseStart, time: time)
        case .ball:
            let t = abs(CGFloat(sin(time * 5)))
            let by = -r * 0.5 - t * r * 2.0
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.3, y: by - r * 0.3, width: r * 0.6, height: r * 0.6)), with: .color(Color(red: 0.95, green: 0.3, blue: 0.3)))
            g.stroke(Path(ellipseIn: CGRect(x: -r * 0.3, y: by - r * 0.3, width: r * 0.6, height: r * 0.6)), with: .color(.white.opacity(0.8)), lineWidth: r * 0.07)
        case .eat:
            let bite = CGFloat((time - brain.poseStart).truncatingRemainder(dividingBy: 2.4) / 2.4)
            let size = r * (0.52 - 0.3 * bite)
            let cx = r * 0.78, cy = r * 0.12
            g.fill(Path(ellipseIn: CGRect(x: cx - size, y: cy - size, width: size * 2, height: size * 2)), with: .color(Color(red: 0.86, green: 0.62, blue: 0.3)))
            for d in [(-0.3, -0.2), (0.25, 0.15), (0.0, 0.3)] as [(CGFloat, CGFloat)] {
                g.fill(Path(ellipseIn: CGRect(x: cx + d.0 * size - r * 0.04, y: cy + d.1 * size - r * 0.04, width: r * 0.08, height: r * 0.08)), with: .color(Color(red: 0.4, green: 0.22, blue: 0.1)))
            }
        case .code:
            // A little laptop seen from behind, hands tapping its base.
            let lid = CGRect(x: -r * 0.95, y: r * 0.3, width: r * 1.9, height: r * 0.98)
            g.fill(Path(roundedRect: lid, cornerRadius: r * 0.1), with: .color(Color(white: 0.8)))
            g.stroke(Path(roundedRect: lid, cornerRadius: r * 0.1), with: .color(Color(white: 0.5)), lineWidth: max(0.6, r * 0.05))
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.13, y: r * 0.69, width: r * 0.26, height: r * 0.26)), with: .color(Color(white: 0.55)))
            g.fill(Path(roundedRect: CGRect(x: -r * 1.1, y: r * 1.26, width: r * 2.2, height: r * 0.16), cornerRadius: r * 0.08), with: .color(Color(white: 0.55)))
            for side in [-1.0, 1.0] as [CGFloat] {
                let tap = max(0, CGFloat(sin(time * 13 + (side > 0 ? 0 : 2.1)))) * r * 0.14
                g.fill(Path(ellipseIn: CGRect(x: side * r * 0.55 - r * 0.2, y: r * 1.12 - tap - r * 0.2, width: r * 0.4, height: r * 0.4)), with: .color(outline))
            }
        case .read:
            let flip = sin(time * 0.9) > 0.92
            let book = CGRect(x: -r * 0.78, y: r * 0.42, width: r * 1.56, height: r * 0.95)
            g.fill(Path(roundedRect: book, cornerRadius: r * 0.1), with: .color(Color(red: 0.3, green: 0.5, blue: 0.8)))
            g.fill(Path(roundedRect: book.insetBy(dx: r * 0.1, dy: r * 0.1), cornerRadius: r * 0.05), with: .color(.white.opacity(0.92)))
            var spine = Path(); spine.move(to: CGPoint(x: 0, y: book.minY + r * 0.1)); spine.addLine(to: CGPoint(x: 0, y: book.maxY - r * 0.1))
            g.stroke(spine, with: .color(.gray), lineWidth: r * 0.05)
            if flip { g.fill(Path(CGRect(x: 0, y: book.minY + r * 0.1, width: r * 0.6, height: book.height - r * 0.2)), with: .color(.gray.opacity(0.35))) }
        case .fish:
            let tip = CGPoint(x: r * 2.5, y: -r * 1.0)
            var rod = Path(); rod.move(to: CGPoint(x: r * 1.15, y: r * 0.2)); rod.addLine(to: tip)
            g.stroke(rod, with: .color(Color(red: 0.55, green: 0.36, blue: 0.2)), style: StrokeStyle(lineWidth: r * 0.12, lineCap: .round))
            let bobY = CGFloat(sin(time * 2.1)) * r * 0.12
            let end = CGPoint(x: tip.x, y: r * 3.0 + bobY)
            var line = Path(); line.move(to: tip); line.addLine(to: end)
            g.stroke(line, with: .color(.white.opacity(0.7)), lineWidth: max(0.6, r * 0.04))
            g.fill(Path(ellipseIn: CGRect(x: end.x - r * 0.14, y: end.y - r * 0.14, width: r * 0.28, height: r * 0.28)), with: .color(Color(red: 1, green: 0.3, blue: 0.3)))
        default: break
        }

        // ---- Floating bits (not mirrored)
        var top = ctx
        top.translateBy(x: c.x, y: c.y)
        if pose == .code {
            let glyphs = ["</>", "{ }", "01", "();"]
            for i in 0..<2 {
                let cycle = time * 0.55 + Double(i) * 0.5
                let phase = cycle.truncatingRemainder(dividingBy: 1)
                let text = Text(glyphs[Int(cycle) % glyphs.count]).font(.system(size: max(6, r * 0.95), weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.45, green: 1, blue: 0.55).opacity(0.9 * (1 - phase)))
                top.draw(text, at: CGPoint(x: r * (1.5 + CGFloat(i) * 0.5) * (i == 0 ? 1 : -1), y: -r * (0.6 + CGFloat(phase) * 1.1)))
            }
        }
        if pose == .sleep {
            for i in 0..<3 {
                let phase = (time * 0.5 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                let text = Text("z").font(.system(size: r * (0.8 + 0.4 * CGFloat(phase)), weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.85 * (1 - phase)))
                top.draw(text, at: CGPoint(x: r * (1.2 + CGFloat(phase) * 1.1), y: -r * (0.7 + CGFloat(phase) * 1.4)))
            }
        }
        if sleeping {
            let dir = brain.facing < 0 ? -1.0 : 1.0
            let blanket = CGRect(x: dir > 0 ? c.x - r * 2.15 : c.x + r * 0.45, y: c.y - r * 0.7, width: r * 1.7, height: r * 1.68)
            ctx.fill(Path(roundedRect: blanket, cornerRadius: r * 0.3), with: .color(Color(red: 0.55, green: 0.65, blue: 0.9).opacity(0.95)))
            for i in 0..<2 {
                var st = Path(); let x = blanket.minX + r * (0.55 + 0.7 * CGFloat(i))
                st.move(to: CGPoint(x: x, y: blanket.minY + r * 0.1)); st.addLine(to: CGPoint(x: x, y: blanket.maxY - r * 0.1))
                ctx.stroke(st, with: .color(.white.opacity(0.35)), lineWidth: r * 0.1)
            }
        }
        if pose == .cheer {
            let t = time - brain.poseStart
            let colors: [Color] = [.red, .yellow, .green, .cyan, .pink, .orange]
            for i in 0..<18 {
                let seed = Double(i) * 12.9898
                let angle = (sin(seed) * 0.5 + 0.5) * 2 * .pi
                let speed = 18 + (cos(seed * 1.7) * 0.5 + 0.5) * 26
                let px = cos(angle) * speed * t * 0.9
                let py = sin(angle) * speed * t * 0.9 - 14 * t + 30 * t * t
                let fade = max(0, 1 - t / 4)
                let rect = CGRect(x: px - 1.5, y: py - r * 1.2 - 1.5, width: 3, height: 3)
                top.fill(Path(rect), with: .color(colors[i % colors.count].opacity(fade)))
            }
        }
        if let bubble = brain.bubble {
            let text = Text(bubble).font(.system(size: max(9, r * 1.15), weight: .heavy, design: .rounded)).foregroundColor(.white)
            top.draw(text, at: CGPoint(x: r * 1.9 * brain.facing, y: -r * 0.7))
        }
    }

    private static func drawNightcap(_ g: inout GraphicsContext, r: CGFloat) {
        var cap = Path()
        cap.move(to: CGPoint(x: -r * 0.75, y: -r * 0.62))
        cap.addQuadCurve(to: CGPoint(x: r * 1.1, y: -r * 1.55), control: CGPoint(x: -r * 0.2, y: -r * 1.95))
        cap.addQuadCurve(to: CGPoint(x: r * 0.75, y: -r * 0.62), control: CGPoint(x: r * 0.5, y: -r * 1.2))
        cap.closeSubpath()
        g.fill(cap, with: .color(Color(red: 0.4, green: 0.5, blue: 0.9)))
        g.fill(Path(roundedRect: CGRect(x: -r * 0.8, y: -r * 0.78, width: r * 1.6, height: r * 0.24), cornerRadius: r * 0.12), with: .color(.white))
        g.fill(Path(ellipseIn: CGRect(x: r * 0.95, y: -r * 1.7, width: r * 0.3, height: r * 0.3)), with: .color(.white))
    }

    private static func drawAccessory(_ g: inout GraphicsContext, _ accessory: BuddyAccessory, r: CGFloat, outline: Color, body: NSColor, time: TimeInterval) {
        switch accessory {
        case .none: break
        case .headband:
            // A band wrapped across the forehead (clipped to the head so it
            // follows the curve), with a knot and two fluttering tails.
            let red = Color(red: 0.88, green: 0.18, blue: 0.24)
            let dark = Color(red: 0.62, green: 0.08, blue: 0.14)
            var clipped = g
            clipped.clip(to: Path(ellipseIn: CGRect(x: -r * 1.04, y: -r * 0.97, width: r * 2.08, height: r * 1.94)))
            var band = Path()
            band.move(to: CGPoint(x: -r * 1.2, y: -r * 0.74))
            band.addQuadCurve(to: CGPoint(x: r * 1.2, y: -r * 0.74), control: CGPoint(x: 0, y: -r * 0.5))
            band.addLine(to: CGPoint(x: r * 1.2, y: -r * 0.44))
            band.addQuadCurve(to: CGPoint(x: -r * 1.2, y: -r * 0.44), control: CGPoint(x: 0, y: -r * 0.2))
            band.closeSubpath()
            clipped.fill(band, with: .color(red))
            var edge = Path()
            edge.move(to: CGPoint(x: -r * 1.2, y: -r * 0.44))
            edge.addQuadCurve(to: CGPoint(x: r * 1.2, y: -r * 0.44), control: CGPoint(x: 0, y: -r * 0.2))
            clipped.stroke(edge, with: .color(dark), lineWidth: r * 0.07)
            // Knot and tails on the right side.
            let knot = CGPoint(x: r * 0.98, y: -r * 0.52)
            for (dx, dy, c) in [(r * 0.55, -r * 0.1, r * 0.1), (r * 0.5, r * 0.34, -r * 0.1)] as [(CGFloat, CGFloat, CGFloat)] {
                var tail = Path()
                tail.move(to: knot)
                tail.addQuadCurve(to: CGPoint(x: knot.x + dx, y: knot.y + dy), control: CGPoint(x: knot.x + dx * 0.5, y: knot.y + dy * 0.2 + c))
                tail.addLine(to: CGPoint(x: knot.x + dx * 0.78, y: knot.y + dy * 0.7 - c * 0.5))
                tail.closeSubpath()
                g.fill(tail, with: .color(red))
                g.stroke(tail, with: .color(dark), lineWidth: r * 0.05)
            }
            g.fill(Path(ellipseIn: CGRect(x: knot.x - r * 0.15, y: knot.y - r * 0.15, width: r * 0.3, height: r * 0.3)), with: .color(dark))
        case .cap:
            // A baseball cap: dome over the top of the head, a seam, a button and a brim out front.
            let blue = Color(red: 0.2, green: 0.45, blue: 0.88)
            let navy = Color(red: 0.12, green: 0.28, blue: 0.62)
            var dome = Path()
            dome.move(to: CGPoint(x: -r * 1.02, y: -r * 0.42))
            dome.addCurve(to: CGPoint(x: r * 1.02, y: -r * 0.42),
                          control1: CGPoint(x: -r * 1.1, y: -r * 1.75),
                          control2: CGPoint(x: r * 1.1, y: -r * 1.75))
            dome.addQuadCurve(to: CGPoint(x: -r * 1.02, y: -r * 0.42), control: CGPoint(x: 0, y: -r * 0.28))
            dome.closeSubpath()
            g.fill(dome, with: .color(blue))
            var seam = Path()
            seam.move(to: CGPoint(x: 0, y: -r * 1.32))
            seam.addQuadCurve(to: CGPoint(x: 0, y: -r * 0.33), control: CGPoint(x: r * 0.18, y: -r * 0.85))
            g.stroke(seam, with: .color(navy.opacity(0.7)), lineWidth: r * 0.06)
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.1, y: -r * 1.4, width: r * 0.2, height: r * 0.2)), with: .color(navy))
            var brim = Path()
            brim.move(to: CGPoint(x: r * 0.2, y: -r * 0.46))
            brim.addQuadCurve(to: CGPoint(x: r * 1.75, y: -r * 0.3), control: CGPoint(x: r * 1.2, y: -r * 0.72))
            brim.addQuadCurve(to: CGPoint(x: r * 0.3, y: -r * 0.28), control: CGPoint(x: r * 1.2, y: -r * 0.12))
            brim.closeSubpath()
            g.fill(brim, with: .color(navy))
            var rim = Path()
            rim.move(to: CGPoint(x: -r * 1.02, y: -r * 0.42))
            rim.addQuadCurve(to: CGPoint(x: r * 1.02, y: -r * 0.42), control: CGPoint(x: 0, y: -r * 0.28))
            g.stroke(rim, with: .color(navy), lineWidth: r * 0.1)
        case .bow:
            let col = Color(red: 1, green: 0.45, blue: 0.62)
            var l = Path(); l.move(to: CGPoint(x: -r * 0.05, y: -r * 1.02)); l.addLine(to: CGPoint(x: -r * 0.65, y: -r * 1.4)); l.addLine(to: CGPoint(x: -r * 0.6, y: -r * 0.7)); l.closeSubpath()
            var rr = Path(); rr.move(to: CGPoint(x: r * 0.05, y: -r * 1.02)); rr.addLine(to: CGPoint(x: r * 0.65, y: -r * 1.4)); rr.addLine(to: CGPoint(x: r * 0.6, y: -r * 0.7)); rr.closeSubpath()
            g.fill(l, with: .color(col)); g.fill(rr, with: .color(col))
            g.fill(Path(ellipseIn: CGRect(x: -r * 0.14, y: -r * 1.18, width: r * 0.28, height: r * 0.28)), with: .color(Color(red: 0.9, green: 0.3, blue: 0.5)))
        case .crown:
            var p = Path()
            p.move(to: CGPoint(x: -r * 0.55, y: -r * 0.85))
            p.addLine(to: CGPoint(x: -r * 0.62, y: -r * 1.55))
            p.addLine(to: CGPoint(x: -r * 0.25, y: -r * 1.2))
            p.addLine(to: CGPoint(x: 0, y: -r * 1.65))
            p.addLine(to: CGPoint(x: r * 0.25, y: -r * 1.2))
            p.addLine(to: CGPoint(x: r * 0.62, y: -r * 1.55))
            p.addLine(to: CGPoint(x: r * 0.55, y: -r * 0.85))
            p.closeSubpath()
            g.fill(p, with: .color(Color(red: 1, green: 0.82, blue: 0.25)))
            g.stroke(p, with: .color(Color(red: 0.75, green: 0.55, blue: 0.1)), style: StrokeStyle(lineWidth: r * 0.1, lineJoin: .round))
        case .sprout:
            // A little seedling growing out of the top of his head.
            let stemCol = Color(red: 0.28, green: 0.58, blue: 0.24)
            var stem = Path()
            stem.move(to: CGPoint(x: 0, y: -r * 0.9))
            stem.addQuadCurve(to: CGPoint(x: r * 0.03, y: -r * 1.06), control: CGPoint(x: -r * 0.06, y: -r * 1.0))
            g.stroke(stem, with: .color(stemCol), style: StrokeStyle(lineWidth: r * 0.13, lineCap: .round))
            for (angle, scale) in [(-158.0, 0.68), (-22.0, 0.68)] as [(Double, CGFloat)] {
                var leafCtx = g
                leafCtx.translateBy(x: r * 0.03, y: -r * 1.06)
                leafCtx.rotate(by: .degrees(angle))
                var leaf = Path()
                leaf.move(to: .zero)
                leaf.addQuadCurve(to: CGPoint(x: r * 0.95 * scale, y: 0), control: CGPoint(x: r * 0.5 * scale, y: -r * 0.55 * scale))
                leaf.addQuadCurve(to: .zero, control: CGPoint(x: r * 0.5 * scale, y: r * 0.5 * scale))
                leafCtx.fill(leaf, with: .linearGradient(Gradient(colors: [Color(red: 0.5, green: 0.85, blue: 0.35), Color(red: 0.25, green: 0.65, blue: 0.25)]), startPoint: .zero, endPoint: CGPoint(x: r * 0.95 * scale, y: 0)))
                var vein = Path()
                vein.move(to: .zero); vein.addLine(to: CGPoint(x: r * 0.7 * scale, y: 0))
                leafCtx.stroke(vein, with: .color(Color(red: 0.2, green: 0.5, blue: 0.2).opacity(0.7)), lineWidth: r * 0.04)
            }
        default:
            drawSkin(&g, accessory, r: r, time: time)
        }
    }
}

// MARK: - Overlay around the notch

/// Drawn over the closed notch. Sized by the notch it sits on; he can also
/// hang below its bottom edge.
struct BuddyOverlay: View {
    let mode: BuddyWorld.Mode
    let notchWidth: CGFloat
    let height: CGFloat
    let clearance: CGFloat
    let music: Bool
    let alert: Bool
    let curious: Bool
    var canHang = true
    /// Owned by the caller (the menu-bar window feeds clicks to it).
    var sharedBrain: BuddyBrain?

    @StateObject private var brainBox = BrainBox()
    @Default(.buddyColor) private var colorHex
    @Default(.buddyAccessory) private var accessoryRaw
    @Default(.buddyName) private var name
    @Default(.buddyReactsToEvents) private var reacts
    @Default(.buddyClickable) private var clickable

    /// Seconds since the last mouse or keyboard event.
    static func userIdleSeconds() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    final class BrainBox: ObservableObject { let brain = BuddyBrain() }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let r = min(max((height - 4) / 3.1, 5), 9)
            let dropRoom = r * 2.9 + clearance
            let world = BuddyWorld(
                mode: mode, width: w, height: height, notchWidth: notchWidth, clearance: clearance,
                music: music, alert: alert, curious: curious, reacts: reacts,
                canHang: canHang && !alert
            )
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let brain = sharedBrain ?? brainBox.brain
                var live = world
                let _ = { live.userIdle = BuddyOverlay.userIdleSeconds(); live.appMode = BuddyAppWatcher.shared.mode }()
                let _ = brain.step(now: t, world: live)
                let cx = w / 2 + brain.x
                let groundY = height / 2 - r * 0.4
                let edgeY = height + clearance
                let hangY = edgeY + r * 1.45
                let sitY = height - r * 0.95
                let rr = r
                let cy = brain.isHeld ? brain.heldY : groundY + (hangY - groundY) * brain.hangBlend + (sitY - groundY) * brain.lowerBlend
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        var c = ctx
                        // The notch itself hides him in the middle; below the
                        // bottom edge he is free to dangle.
                        let notchHalf = notchWidth / 2
                        var clip = Path()
                        clip.addRect(CGRect(x: 0, y: 0, width: max(0, w / 2 - notchHalf), height: height))
                        clip.addRect(CGRect(x: w / 2 + notchHalf, y: 0, width: max(0, w / 2 - notchHalf), height: height))
                        clip.addRect(CGRect(x: -20, y: height - 1, width: w + 40, height: dropRoom + 24))
                        if mode == .perch {
                            clip = Path(CGRect(x: -20, y: height - 1, width: w + 40, height: dropRoom + 24))
                        }
                        if !brain.isHeld { c.clip(to: clip) }
                        BuddyPainter.draw(
                            &c, brain: brain, center: CGPoint(x: cx, y: cy), r: rr,
                            body: BuddyColor.color(hex: colorHex),
                            accessory: BuddyAccessory(rawValue: accessoryRaw) ?? .none,
                            time: t, edgeY: brain.hangBlend > 0.5 ? edgeY : nil
                        )
                    }
                    if clickable, sharedBrain == nil, mode == .roam, brain.hangBlend < 0.3,
                       abs(brain.x) > notchWidth / 2 + r * 0.4 {
                        Color.clear
                            .frame(width: r * 3, height: height)
                            .contentShape(Rectangle())
                            .onTapGesture { brain.poke(now: Date.timeIntervalSinceReferenceDate, name: name) }
                            .position(x: cx, y: height / 2)
                    }
                }
            }
            .frame(width: w, height: height + dropRoom, alignment: .top)
            .onReceive(NotificationCenter.default.publisher(for: .buddyCelebrate)) { _ in
                (sharedBrain ?? brainBox.brain).celebrate()
            }
            .onReceive(NotificationCenter.default.publisher(for: .buddyReact)) { note in
                guard Defaults[.buddyReactsToEvents] else { return }
                (sharedBrain ?? brainBox.brain).react(kind: note.userInfo?["kind"] as? String ?? "clipboard")
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
