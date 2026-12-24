//
//  ExtrasSettingsView.swift
//  boringNotch
//
//  The smaller add-ons: night mode, proximity brightness, Low Power Mode toggle and the
//  rest. Each lives in its own section so a feature can be found, tried and switched
//  off in one place.
//

import Defaults
import SwiftUI

struct ExtrasSettingsView: View {
    var body: some View {
        Form {
            EyeBreakSection()
            QRSection()
            MessageSection()
            WatchSection()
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
    @Default(.proximityStrongRSSI) private var strong
    @Default(.proximityDimLevel) private var dimLevel
    @Default(.proximityAwaySeconds) private var seconds
    @ObservedObject private var guardian = ProximityGuard.shared
    @State private var devices: [PairedDevice] = []

    private var enabled: Bool { FeatureFlag.proximity.isEnabled(overrides: overrides) }

    var body: some View {
        Section {
            flagToggle(.proximity, info: "The screen dims as a Bluetooth device you carry (like AirPods) gets farther from the Mac and comes back as it gets closer. Touching the keyboard or mouse always brings full brightness back at once.")
            if enabled {
                Picker("Device you carry", selection: $address) {
                    Text("None").tag("")
                    ForEach(devices) { Text($0.name).tag($0.address) }
                }
                if !address.isEmpty {
                    HStack {
                        Text("Right now").foregroundStyle(.secondary)
                        Spacer()
                        Text(statusText).foregroundStyle(guardian.dimFactor < 0.99 ? .orange : .secondary)
                    }
                    .font(.caption)
                    HStack {
                        Text("Dimmest")
                        Slider(value: $dimLevel, in: 0.05...0.8)
                        Text("\(Int(dimLevel * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    Button("I'm sitting at my Mac: use this signal as “close”") { guardian.calibrateNear() }
                        .disabled(guardian.lastRSSI == nil)
                    HStack {
                        Text("Full brightness above")
                        Slider(value: Binding(get: { Double(strong) }, set: { strong = max(Int($0), weak + 6) }), in: -90 ... -40, step: 1)
                        Text("\(strong) dBm").monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                    HStack {
                        Text("Dimmest below")
                        Slider(value: Binding(get: { Double(weak) }, set: { weak = min(Int($0), strong - 6) }), in: -100 ... -50, step: 1)
                        Text("\(weak) dBm").monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                    HStack {
                        Text("If it disconnects, dim after")
                        Slider(value: $seconds, in: 5...120, step: 5)
                        Text("\(Int(seconds)) s").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            }
        } header: {
            Text("Proximity brightness")
        } footer: {
            HelpText("Works with a device that stays connected to this Mac over Bluetooth, like AirPods or a headset. An iPhone or Apple Watch usually isn't connected that way, and macOS doesn't let apps measure their distance, so they can't be used. Earbuds connected to your phone instead count as far away, but the screen only dims while you aren't using the Mac. Your own brightness is remembered and restored, and if you change it yourself while dimmed, that becomes the new normal.")
        }
        .onAppear { devices = ProximityGuard.pairedDevices() }
        .onChange(of: address) { _, _ in
            ProximityGuard.shared.refresh()
            ProximityDimController.shared.refresh()
        }
    }

    private var statusText: String {
        if !guardian.deviceConnected { return String(localized: "Not connected: counts as far") + " · \(Int(guardian.dimFactor * 100))%" }
        let signal = guardian.lastRSSI.map { "\($0) dBm · " } ?? ""
        return signal + String(localized: "brightness \(Int(guardian.dimFactor * 100))%")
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

private struct EyeBreakSection: View {
    @Default(.featureFlagOverrides) private var overrides
    @Default(.eyeBreakMinutes) private var minutes
    @Default(.postureReminders) private var posture
    @Default(.postureMinutes) private var postureMinutes
    @ObservedObject private var manager = EyeBreakManager.shared

    private var enabled: Bool { FeatureFlag.eyeBreaks.isEnabled(overrides: overrides) }

    var body: some View {
        Section {
            flagToggle(.eyeBreaks, info: "Every so many minutes of real use, a banner asks you to look 20 feet away for 20 seconds. Time only counts while you are using the Mac, and stepping away counts as the break.")
            if enabled {
                Stepper("Every \(minutes) minutes", value: $minutes, in: 10...60, step: 5)
                Toggle("Also remind me about posture", isOn: $posture)
                if posture { Stepper("Posture every \(postureMinutes) minutes", value: $postureMinutes, in: 20...120, step: 5) }
                HStack {
                    Text("Next break in about \(manager.minutesUntilBreak) min").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try it") { manager.preview() }.buttonStyle(.borderless)
                }
            }
        } header: {
            Text("Eye breaks")
        }
        .onChange(of: overrides) { _, _ in manager.refresh() }
        .onChange(of: minutes) { _, _ in manager.refresh() }
        .onChange(of: posture) { _, _ in manager.refresh() }
        .onChange(of: postureMinutes) { _, _ in manager.refresh() }
    }
}

private struct QRSection: View {
    var body: some View {
        Section {
            flagToggle(.qrTools, info: "Adds two commands to Search (type > in the Search tab): make a QR code from what you copied, and read a QR code from an image you copied. Reading the live screen would need Screen Recording permission, so take a screenshot to the clipboard instead (⌃⌘⇧4).")
        } header: {
            Text("QR codes")
        }
    }
}

private struct MessageSection: View {
    @Default(.featureFlagOverrides) private var overrides
    @Default(.selfMessageRecipient) private var recipient
    @State private var status: String?
    @State private var sending = false

    private var enabled: Bool { FeatureFlag.messageToSelf.isEnabled(overrides: overrides) }

    var body: some View {
        Section {
            flagToggle(.messageToSelf, info: "Send text or the clipboard to your own iPhone as an iMessage. In Search, type > then “send …”, or choose “Send the clipboard to my iPhone”.")
            if enabled {
                TextField("Your phone number or Apple ID email", text: $recipient)
                    .textContentType(.emailAddress)
                HStack {
                    if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Send a test") {
                        sending = true
                        status = nil
                        Task {
                            let result = await XPCHelperClient.shared.sendMessage("Hello from your Mac's notch", to: recipient)
                            sending = false
                            status = result.sent ? String(localized: "Sent") : String(localized: "Couldn't send. macOS may be asking whether the helper can control Messages.")
                        }
                    }
                    .disabled(sending || !HelperScripts.isValidRecipient(recipient))
                }
            }
        } header: {
            Text("Message to yourself")
        } footer: {
            HelpText("Messages are sent by the Boring Notch helper, so macOS asks once whether it may control Messages. Nothing leaves your Mac except the iMessage itself.")
        }
    }
}

private struct WatchSection: View {
    @Default(.featureFlagOverrides) private var overrides
    @Default(.watchPairingCode) private var code
    @Default(.watchAllowControl) private var allowControl
    @Default(.watchShareClipboard) private var shareClipboard
    @ObservedObject private var bridge = WatchBridge.shared

    private var enabled: Bool { FeatureFlag.watchBridge.isEnabled(overrides: overrides) }

    var body: some View {
        Section {
            flagToggle(.watchBridge, info: "Shows what is playing on your Apple Watch and lets it play, pause and skip. The Mac shares this only on your local network, and only with a watch that sends the pairing code below.")
            if enabled {
                HStack {
                    Text("Pairing code")
                    Spacer()
                    Text(code).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                    Button("New code") { bridge.newCode() }.buttonStyle(.borderless)
                }
                HStack {
                    Text("Mac address")
                    Spacer()
                    Text(bridge.address).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Toggle(isOn: $allowControl) {
                    SettingLabel("Let the watch control this Mac", info: "Slide next/previous keys, the volume, and locking or sleeping the screen. Nothing else: it can't type or click. Locking needs the helper to have Accessibility permission (see Diagnostics).")
                }
                Toggle(isOn: $shareClipboard) {
                    SettingLabel("Show my clipboard on the watch", info: "Sends your last five copied texts to the watch. The link between the Mac and the watch is not encrypted, so only turn this on at home or on a network you trust.")
                }
                HStack {
                    Text("Status").foregroundStyle(.secondary)
                    Spacer()
                    Text(status).foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            HelpText("The Watch app is a separate target (BoringNotchWatch) that you build and install from Xcode with your own signing team. Type the address and code into it once. The watch must be on the same Wi-Fi as this Mac. Five wrong codes lock pairing for five minutes, and a new code signs out every watch.")
        }
        .onChange(of: overrides) { _, _ in bridge.refresh() }
    }

    private var status: String {
        if let failure = bridge.failure { return failure }
        if !bridge.isRunning { return String(localized: "Starting…") }
        guard let seen = bridge.lastSeen else { return String(localized: "Waiting for a watch") }
        return String(localized: "Last contact \(seen.formatted(.relative(presentation: .named)))")
    }
}
