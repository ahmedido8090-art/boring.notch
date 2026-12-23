//
//  FeelSettingsView.swift
//  boringNotch
//
//  Haptics, sound and motion, with a Try button beside every choice so nothing
//  has to be guessed.
//

import Defaults
import SwiftUI

struct FeelSettingsView: View {
    @Default(.enableHaptics) private var haptics
    @Default(.hapticStrength) private var strength
    @Default(.soundPack) private var pack
    @Default(.soundVolume) private var volume
    @Default(.mutedFeedbackEvents) private var muted
    @Default(.motionStyle) private var motion
    @Default(.featureFlagOverrides) private var overrides

    private var soundsOn: Bool { FeatureFlag.soundEffects.isEnabled(overrides: overrides) }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { FeatureFlag.hapticFeedback.isEnabled(overrides: overrides) && haptics },
                    set: { on in haptics = on; FeatureFlag.hapticFeedback.setEnabled(on) }
                )) {
                    SettingLabel("Haptic feedback", info: "A small tap on the trackpad when the notch opens, closes, a file lands, something is copied or a device connects.")
                }
                Picker(selection: $strength) {
                    ForEach(HapticStrength.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel("Strength", info: "Subtle uses the lightest tap. Firm uses a stronger one for opening, dropping and arriving items.")
                }
                .pickerStyle(.segmented)
                .onChange(of: strength) { _, new in NotchFeedback.preview(.open, strength: new, pack: pack, volume: volume, sound: false) }
                .disabled(!haptics)
            } header: {
                Text("Haptics")
            } footer: {
                HelpText("Haptics need a Force Touch trackpad. Other pointing devices won't feel anything.")
            }

            Section {
                Toggle(isOn: Binding(get: { soundsOn }, set: { FeatureFlag.soundEffects.setEnabled($0) })) {
                    SettingLabel("Sound effects", info: "Short, quiet sounds for notch events. Off by default.")
                }
                Picker("Sound pack", selection: $pack) {
                    ForEach(SoundPack.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!soundsOn)
                .onChange(of: pack) { _, new in NotchFeedback.preview(.drop, strength: .off, pack: new, volume: volume) }
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $volume, in: 0...1) { editing in
                        if !editing { NotchFeedback.preview(.copy, strength: .off, pack: pack, volume: volume) }
                    }
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .disabled(!soundsOn)
            } header: {
                Text("Sound")
            } footer: {
                HelpText("Uses the sounds built into macOS, so nothing extra is installed. They follow the volume you set here, not the system volume slider's keyboard feedback.")
            }

            Section {
                ForEach(FeedbackEvent.allCases) { event in
                    HStack {
                        Text(event.title)
                        Spacer()
                        if pack.sound(for: event) == nil {
                            Text("No sound in this pack").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Toggle("", isOn: Binding(
                                get: { !muted.contains(event.rawValue) },
                                set: { on in
                                    muted.removeAll { $0 == event.rawValue }
                                    if !on { muted.append(event.rawValue) }
                                })).labelsHidden().disabled(!soundsOn)
                        }
                        Button("Try") {
                            NotchFeedback.preview(event, strength: haptics ? strength : .off, pack: pack, volume: volume, sound: soundsOn && !muted.contains(event.rawValue))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Try each event")
            } footer: {
                HelpText("Try plays the haptic at your strength and the sound if sounds are on. The switch silences just that event's sound.")
            }

            Section {
                Toggle(isOn: Binding(get: { FeatureFlag.fluidMotion.isEnabled(overrides: overrides) }, set: { FeatureFlag.fluidMotion.setEnabled($0) })) {
                    SettingLabel("Fluid motion", info: "Opening and closing settle like liquid, and shelf items lift toward the pointer. Turn off for the original springs.")
                }
                Picker("Style", selection: $motion) {
                    ForEach(MotionStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!FeatureFlag.fluidMotion.isEnabled(overrides: overrides))
            } header: {
                Text("Motion")
            } footer: {
                HelpText(NotchAccessibility.reduceMotion
                    ? "Reduce motion is on, so every move is a short fade whatever you choose here. Change it in Accessibility."
                    : "Open the notch to see the difference. Reduce motion in Accessibility overrides this.")
            }
        }
        .navigationTitle("Feel")
    }
}
