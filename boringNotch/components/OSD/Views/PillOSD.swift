//
//  PillOSD.swift
//  boringNotch
//
//  The "Pill" look of the volume / brightness overlay: a big icon that
//  reacts to the level, a thick bar tinted by the album art, and a large
//  number that counts up and down. Holding ⌥ with fine steps on shows a
//  small "Fine" tag.
//

import SwiftUI
import Defaults

struct PillOSD: View {
    var eventType: SneakContentType
    @Binding var value: CGFloat
    var icon: String
    var accent: Color?
    var sendEventBack: (CGFloat) -> Void

    @ObservedObject private var music = MusicManager.shared
    @Default(.optionKeyAction) private var optionAction
    @State private var fine = false

    /// Album colour while music plays, otherwise whatever the OSD was given, otherwise the app accent.
    private var tint: Color {
        if let accent { return accent }
        if eventType == .volume, music.isPlaying, Defaults[.playerColorTinting] {
            return Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.6)
        }
        if eventType == .brightness { return Color(red: 1, green: 0.8, blue: 0.35) }
        return Defaults[.systemEventIndicatorUseAccent] ? Color.effectiveAccent : .white
    }

    private var symbol: String {
        if !icon.isEmpty { return icon }
        switch eventType {
        case .volume: return AudioOutputRouteResolver.shared.volumeSymbol(for: value)
        case .brightness: return value < 0.3 ? "sun.min.fill" : "sun.max.fill"
        case .backlight: return value > 0.5 ? "light.max" : "light.min"
        case .mic: return value > 0 ? "mic.fill" : "mic.slash.fill"
        default: return "circle"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.22))
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                    .scaleEffect(eventType == .volume && value.isZero ? 0.85 : 1)
                    .opacity(eventType == .volume && value.isZero ? 0.7 : 1)
            }
            .frame(width: 30, height: 30)

            if eventType == .mic {
                Text(value > 0 ? "Mic on" : "Mic muted")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                DraggableProgressBar(value: $value, onChange: sendEventBack, accentColor: tint, thickness: 10)
                    .frame(minWidth: 80)
                if Defaults[.showClosedNotchOSDPercentage] {
                    ZStack(alignment: .topTrailing) {
                        Text(Int((value * 100).rounded()), format: .number)
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .contentTransition(.numericText(value: Double(value)))
                            .animation(.smooth(duration: 0.18), value: value)
                            .frame(width: 44, alignment: .trailing)
                        if fine {
                            Text("FINE")
                                .font(.system(size: 7, weight: .bold, design: .rounded))
                                .padding(.horizontal, 3).padding(.vertical, 1)
                                .background(Capsule().fill(tint.opacity(0.9)))
                                .foregroundStyle(.black)
                                .offset(y: -9)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.2), value: fine)
        .onChange(of: value) { _, _ in
            fine = optionAction == .fineSteps && NSEvent.modifierFlags.contains(.option)
        }
    }
}
