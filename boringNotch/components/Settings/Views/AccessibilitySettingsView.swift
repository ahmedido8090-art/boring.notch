//
//  AccessibilitySettingsView.swift
//  boringNotch
//

import Defaults
import SwiftUI

struct AccessibilitySettingsView: View {
    @Default(.reduceMotionOverride) private var motion
    @Default(.reduceTransparencyOverride) private var transparency
    @Default(.increaseContrastOverride) private var contrast

    var body: some View {
        Form {
            Section {
                picker("Reduce motion", selection: $motion, info: "Replaces springs and slides with short fades, and turns off the glow's movement, tempo pulse and drop bursts.")
                picker("Reduce transparency", selection: $transparency, info: "Draws the notch's panels and banners solid instead of blurred.")
                picker("Increase contrast", selection: $contrast, info: "Brighter secondary text and stronger outlines on banners and rings.")
            } header: {
                Text("Display")
            } footer: {
                HelpText("“Follow system” uses the matching option in System Settings → Accessibility → Display. Choose Always or Never to differ from it in this app only.")
            }
        }
        .navigationTitle("Accessibility")
    }

    private func picker(_ title: LocalizedStringKey, selection: Binding<AccessibilityOverride>, info: LocalizedStringKey) -> some View {
        Picker(selection: selection) {
            ForEach(AccessibilityOverride.allCases) { Text($0.title).tag($0) }
        } label: {
            SettingLabel(title, info: info)
        }
    }
}
