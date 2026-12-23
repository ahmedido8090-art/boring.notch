//
//  ExtrasSettingsView.swift
//  boringNotch
//
//  The smaller add-ons: night mode, proximity privacy, Low Power Mode toggle and the
//  rest. Each lives in its own section so a feature can be found, tried and switched
//  off in one place.
//

import Defaults
import SwiftUI

struct ExtrasSettingsView: View {
    var body: some View {
        Form {
            NightModeSection()
            ProximitySection()
            PowerSection()
        }
        .navigationTitle("Extras")
    }
}

private func flagToggle(_ flag: FeatureFlag, info: LocalizedStringKey) -> some View {
    Toggle(isOn: Binding(get: { flag.isEnabled }, set: { flag.setEnabled($0) })) {
        SettingLabel(LocalizedStringKey(flag.title), info: info)
    }
}

private struct NightModeSection: View {
    @Default(.featureFlagOverrides) private var overrides
    @Default(.nightModeSetting) private var setting
    @Default(.nightStartMinute) private var start
    @Default(.nightEndMinute) private var end
    @Default(.nightDimLevel) private var dim
    @ObservedObject private var clock = NightModeClock.shared

    private var enabled: Bool { FeatureFlag.nightMode.isEnabled(overrides: overrides) }

    var body: some View {
        Section {
            flagToggle(.nightMode, info: "Dims the screen-edge glow and the visualizer in the evening so they don't light up a dark room. It uses the clock (or Dark Mode); the Mac's ambient light sensor isn't available to apps.")
            if enabled {
                Picker("Dim", selection: $setting) {
                    ForEach(NightModeSetting.allCases) { Text($0.title).tag($0) }
                }
                if setting == .schedule {
                    DatePicker("From", selection: minuteBinding($start), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: minuteBinding($end), displayedComponents: .hourAndMinute)
                }
                HStack {
                    Text("Night strength")
                    Slider(value: $dim, in: 0.1...1)
                    Text("\(Int(dim * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                HStack {
                    Text("Right now").foregroundStyle(.secondary)
                    Spacer()
                    Text(clock.factor < 0.999 ? "Dimmed to \(Int(clock.factor * 100))%" : "Full strength")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        } header: {
            Text("Night mode")
        } footer: {
            HelpText("With a schedule, the dimming eases in and out over half an hour instead of switching.")
        }
        .onChange(of: setting) { _, _ in clock.refresh() }
        .onChange(of: start) { _, _ in clock.refresh() }
        .onChange(of: end) { _, _ in clock.refresh() }
        .onChange(of: dim) { _, _ in clock.refresh() }
    }

    /// A DatePicker works in dates; the setting is minutes after midnight.
    private func minuteBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }
}

private struct ProximitySection: View {
    @Default(.featureFlagOverrides) private var overrides
    @Default(.proximityDeviceAddress) private var address
    @Default(.proximityWeakRSSI) private var weak
    @Default(.proximityAwaySeconds) private var seconds
    @ObservedObject private var guardian = ProximityGuard.shared
    @State private var devices: [PairedDevice] = []

    private var enabled: Bool { FeatureFlag.proximity.isEnabled(overrides: overrides) }

    var body: some View {
        Section {
            flagToggle(.proximity, info: "Blurs the clipboard, search results and message text while a Bluetooth device you carry is away from the Mac.")
            if enabled {
                Picker("Device you carry", selection: $address) {
                    Text("None").tag("")
                    ForEach(devices) { Text($0.name).tag($0.address) }
                }
                if !address.isEmpty {
                    HStack {
                        Text("Status").foregroundStyle(.secondary)
                        Spacer()
                        Text(statusText).foregroundStyle(guardian.isAway ? .orange : .secondary)
                    }
                    .font(.caption)
                    HStack {
                        Text("Away after")
                        Slider(value: $seconds, in: 5...120, step: 5)
                        Text("\(Int(seconds)) s").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    HStack {
                        Text("Signal limit")
                        Slider(value: Binding(get: { Double(weak) }, set: { weak = Int($0) }), in: -95 ... -55, step: 1)
                        Text("\(weak) dBm").monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                }
            }
        } header: {
            Text("Proximity privacy")
        } footer: {
            HelpText("Works with devices that stay connected to this Mac over Bluetooth, like AirPods or a headset. An iPhone or Apple Watch usually isn't connected that way, and macOS doesn't let apps measure their distance, so they can't be used. A device that disconnects counts as away.")
        }
        .onAppear { devices = ProximityGuard.pairedDevices() }
        .onChange(of: address) { _, _ in ProximityGuard.shared.refresh() }
    }

    private var statusText: String {
        if !guardian.deviceConnected { return String(localized: "Not connected: counts as away") }
        let signal = guardian.lastRSSI.map { " (\($0) dBm)" } ?? ""
        return (guardian.isAway ? String(localized: "Away") : String(localized: "Here")) + signal
    }
}

private struct PowerSection: View {
    var body: some View {
        Section {
            flagToggle(.lowPowerToggle, info: "Adds a button to the battery menu that turns Low Power Mode on or off. macOS asks for an administrator password (or Touch ID) each time, because only an administrator may change it.")
        } header: {
            Text("Power")
        }
    }
}
