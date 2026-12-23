//
//  SegmentedOSD.swift
//  boringNotch
//
//  A compact volume / brightness overlay made of small tick segments that
//  light up one by one, with a plain number. Click or drag across the
//  ticks to set the level. Holding ⌥ (with "Finer steps") shows a "fine" tag.
//

import SwiftUI
import Defaults

struct SegmentedOSD: View {
    var eventType: SneakContentType
    @Binding var value: CGFloat
    var icon: String
    var accent: Color?
    var sendEventBack: (CGFloat) -> Void

    @ObservedObject private var music = MusicManager.shared
    @Default(.optionKeyAction) private var optionAction
    @State private var fine = false

    private let segments = 20

    private var tint: Color {
        if let accent { return accent }
        if eventType == .volume, music.isPlaying, Defaults[.playerColorTinting] {
            return Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.6)
        }
        if eventType == .brightness { return Color(red: 1, green: 0.82, blue: 0.4) }
        return Defaults[.systemEventIndicatorUseAccent] ? Color.effectiveAccent : .white
    }

    var body: some View {
        HStack(spacing: 10) {
            OSDIconView(eventType: eventType, icon: icon, value: value, accent: nil)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 22)

            if eventType == .mic {
                Text(value > 0 ? "Mic on" : "Mic muted")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        ForEach(0..<segments, id: \.self) { index in
                            let lit = CGFloat(index) < (value * CGFloat(segments)).rounded(.up)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(lit ? tint : Color.white.opacity(0.16))
                                .frame(height: lit ? 14 : 10)
                                .shadow(color: lit ? tint.opacity(0.45) : .clear, radius: 3)
                                .animation(.smooth(duration: 0.12), value: lit)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let level = max(0, min(1, drag.location.x / max(geo.size.width, 1)))
                        let snapped = (level * CGFloat(segments)).rounded() / CGFloat(segments)
                        if snapped != value { value = snapped; sendEventBack(snapped) }
                    })
                }
                .frame(width: 200, height: 16)

                if Defaults[.showClosedNotchOSDPercentage] {
                    HStack(spacing: 4) {
                        if fine {
                            Text("fine")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(tint)
                        }
                        Text(Int((value * 100).rounded()), format: .number)
                            .font(.system(size: 15, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .contentTransition(.numericText(value: Double(value)))
                    }
                    .frame(width: 38, alignment: .trailing)
                    .animation(.smooth(duration: 0.15), value: value)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onChange(of: value) { _, _ in
            fine = optionAction == .fineSteps && NSEvent.modifierFlags.contains(.option)
        }
    }
}
