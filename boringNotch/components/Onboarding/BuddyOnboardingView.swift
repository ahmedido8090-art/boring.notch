//
//  BuddyOnboardingView.swift
//  boringNotch
//
//  Onboarding step: meet the buddy and make him yours (or leave him out).
//

import Defaults
import SwiftUI

struct BuddyOnboardingView: View {
    let onContinue: () -> Void

    @Default(.buddyEnabled) private var enabled
    @Default(.buddyName) private var name
    @Default(.buddyColor) private var colorHex
    @Default(.buddyAccessory) private var accessoryRaw
    @Default(.buddyMenuBar) private var menuBar

    private static let swatches = ["#C99A5B", "#E58A8A", "#8FBF7A", "#7FA8E0", "#B58FD6", "#E8C547", "#9AA0A6"]

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: BuddyColor.color(hex: colorHex)) },
            set: { colorHex = BuddyColor.hex(NSColor($0)) }
        )
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 8)

            Text("Meet your buddy")
                .font(.title)
                .fontWeight(.semibold)

            Text("A tiny potato who lives in your menu bar. He walks around, naps, reads, fishes and dances to your music.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal, 34)

            Toggle("Add a buddy", isOn: $enabled)
                .toggleStyle(.switch)
                .padding(.horizontal, 90)

            if enabled {
                BuddyPreview(height: 32)
                    .frame(width: 300)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Name").frame(width: 70, alignment: .leading)
                        TextField("Brotato", text: $name).textFieldStyle(.roundedBorder)
                    }
                    HStack(alignment: .center) {
                        Text("Colour").frame(width: 70, alignment: .leading)
                        HStack(spacing: 7) {
                            ForEach(Self.swatches, id: \.self) { hex in
                                Circle()
                                    .fill(Color(nsColor: BuddyColor.color(hex: hex)))
                                    .frame(width: 20, height: 20)
                                    .overlay(Circle().stroke(Color.white.opacity(colorHex == hex ? 0.95 : 0), lineWidth: 2))
                                    .onTapGesture { colorHex = hex }
                            }
                            ColorPicker("", selection: colorBinding, supportsOpacity: false).labelsHidden()
                        }
                    }
                    HStack {
                        Text("Style").frame(width: 70, alignment: .leading)
                        Picker("", selection: $accessoryRaw) {
                            ForEach(BuddyAccessory.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                        .labelsHidden()
                    }
                    Toggle("Let him roam the whole menu bar", isOn: $menuBar)
                        .toggleStyle(.checkbox)
                        .padding(.leading, 70)
                }
                .padding(.horizontal, 44)
                .transition(.opacity)
            }

            Spacer()

            Button("Continue", action: onContinue)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            VisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        )
        .animation(.smooth, value: enabled)
    }
}
