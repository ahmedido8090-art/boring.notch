//
//  TourPreviews.swift
//  boringNotch
//
//  Small live SwiftUI mock-ups for the what's-new tour: drawn in code, so they
//  stay in step with the app and need no screenshots.
//

import SwiftUI

/// Bars wearing the colours of a made-up cover, moving to a fake beat.
struct CoverBarsPreview: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let count = 38
                let gap: CGFloat = 3
                let width = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                let colors: [Color] = [.indigo, .purple, .pink, .orange]
                for i in 0..<count {
                    let u = Double(i) / Double(count - 1)
                    let bass = max(0, sin(t * 4.2)) * (1 - u)
                    let level = 0.18 + 0.5 * abs(sin(t * 2.1 + Double(i) * 0.55)) * (0.4 + 0.6 * (1 - u * 0.5)) + 0.3 * bass
                    let h = size.height * min(1, level)
                    let color = Self.sample(colors, u)
                    context.fill(
                        Path(roundedRect: CGRect(x: CGFloat(i) * (width + gap), y: 0, width: width, height: h), cornerRadius: width / 2),
                        with: .color(color))
                }
            }
        }
        .frame(width: 300, height: 56)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black))
    }

    private static func sample(_ colors: [Color], _ u: Double) -> Color {
        let scaled = u * Double(colors.count - 1)
        let i = min(Int(scaled), colors.count - 2)
        let f = scaled - Double(i)
        let a = NSColor(colors[i]).usingColorSpace(.sRGB) ?? .white
        let b = NSColor(colors[i + 1]).usingColorSpace(.sRGB) ?? .white
        return Color(red: a.redComponent + (b.redComponent - a.redComponent) * f,
                     green: a.greenComponent + (b.greenComponent - a.greenComponent) * f,
                     blue: a.blueComponent + (b.blueComponent - a.blueComponent) * f)
    }
}

/// The soft glow at the top of the screen, breathing.
struct GlowPreview: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let beat = 0.55 + 0.45 * max(0, sin(t * 3.4))
            ZStack(alignment: .top) {
                Color(white: 0.08)
                EllipticalGradient(
                    stops: (0...20).map { i in
                        let x = Double(i) / 20
                        return .init(color: Color.pink.opacity(0.7 * beat * exp(-3 * x * x) * (1 - x * x * x)), location: x)
                    },
                    center: .top, startRadiusFraction: 0, endRadiusFraction: 0.9)
                Capsule().fill(.black).frame(width: 90, height: 14).padding(.top, -7)
            }
        }
        .frame(width: 300, height: 90)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// The drop zone after a file lands: every action with its name, plus the Undo chip.
struct DropActionsPreview: View {
    private let actions = [("doc.on.clipboard", "Copy path"), ("link", "Markdown link"), ("dot.radiowaves.left.and.right", "AirDrop"),
                           ("doc.zipper", "Compress"), ("folder", "Move to…"), ("arrow.triangle.2.circlepath", "Convert…")]

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 4) {
                Image(systemName: "doc.richtext.fill").font(.system(size: 28)).foregroundStyle(.white.opacity(0.85))
                Text("Invoice.pdf").font(.system(size: 10, weight: .semibold))
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.3)))
                    .foregroundStyle(.orange)
            }
            .frame(width: 84)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(actions, id: \.1) { symbol, title in
                    HStack(spacing: 4) {
                        Image(systemName: symbol).font(.system(size: 10))
                        Text(title).font(.system(size: 9, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.12)))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.green.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [6])))
    }
}

/// A device banner with the new "works for about" line.
struct DeviceTimePreview: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "airpodspro").font(.system(size: 26))
            VStack(alignment: .leading, spacing: 1) {
                Text("AirPods Pro").font(.system(size: 13, weight: .semibold))
                Text("Connected · works for about 4 h 30 min")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer(minLength: 0)
            ForEach(["L 86", "R 90", "Case 18"], id: \.self) { label in
                Text(label).font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.14)))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(width: 380, height: 58)
        .background(Capsule().fill(.black))
    }
}
