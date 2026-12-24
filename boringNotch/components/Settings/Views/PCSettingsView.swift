//
//  PCSettingsView.swift
//  boringNotch
//
//  My PC: pair with the Windows companion, see the connection, and switch each kind of sharing.
//

import Defaults
import SwiftUI

struct PCSettingsView: View {
    @Default(.pcLinkEnabled) private var enabled
    @Default(.pcLinkHost) private var host
    @Default(.pcLinkPaused) private var paused
    @Default(.pcLinkControlPC) private var controlPC
    @Default(.pcLinkAllowControlMac) private var allowControlMac
    @Default(.pcLinkShareClipboard) private var shareClipboard
    @Default(.pcLinkSound) private var sound
    @Default(.pcLinkSoundCushionMs) private var cushion
    @Default(.pcLinkQuality) private var quality
    @Default(.pcLinkAllowFiles) private var allowFiles
    @Default(.pcLinkAutoUpdate) private var autoUpdate
    @State private var confirming: PCPower.Action?
    @ObservedObject private var status = PCLinkClient.shared.status
    @State private var code = ""
    @State private var pairing = false
    @State private var message: String?
    @State private var paired = PCLinkCredentials.load() != nil

    private var updateSummary: String {
        guard let pc = status.pcBuild else { return String(localized: "The PC's companion has no version yet") }
        return pc == status.bundledBuild ? String(localized: "The PC runs the newest companion (\(pc))") : String(localized: "The PC runs \(pc); this Mac carries \(status.bundledBuild ?? "none")")
    }

    var body: some View {
        Form {
            Section {
                Toggle("Connect to my PC", isOn: $enabled)
                if enabled {
                    TextField("PC address", text: $host, prompt: Text("192.168.1.20"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { PCLinkClient.shared.refresh() }
                    LabeledContent("Status") {
                        HStack(spacing: 6) {
                            Circle().fill(statusColor).frame(width: 8, height: 8)
                            Text(statusText)
                            if let rtt = status.roundTripMs, status.state == .connected {
                                Text(String(format: "· %.0f ms", rtt)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            } header: {
                Text("My PC")
            } footer: {
                HelpText("Both computers must be on the same network. Everything between them is encrypted, and the Mac only talks to a PC whose certificate it saw when you paired.")
            }

            if enabled {
                Section {
                    if paired {
                        HStack {
                            Label("Paired", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                            Spacer()
                            Button("Forget this PC", role: .destructive) {
                                PCLinkClient.shared.forgetPC()
                                paired = false
                            }
                        }
                        Toggle("Pause sharing", isOn: $paused)
                        Toggle("Control the PC from its window here", isOn: $controlPC)
                        Toggle("Let the PC control this Mac", isOn: $allowControlMac)
                        Toggle("Share copied text with the PC", isOn: $shareClipboard)
                        Toggle("Sound follows the screen being watched", isOn: $sound)
                        if sound {
                            HStack {
                                Text("Smooth sound")
                                Slider(value: $cushion, in: 15...200, step: 5)
                                Text("\(Int(cushion)) ms").monospacedDigit().frame(width: 52, alignment: .trailing)
                            }
                            HelpText("Wi-Fi delivers data in short bursts, so the PC's sound is held back a little to stay smooth, and the picture is held back by the same amount so they stay together. Raise it if the sound crackles, lower it for a more immediate picture, or turn the sound off for an instant picture.")
                        }
                        Picker("Picture quality", selection: $quality) {
                            ForEach(PCQuality.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        HelpText(LocalizedStringKey(quality.detail + ". Changing it restarts the picture for a moment."))
                        Toggle("Let the PC send files to my shelf", isOn: $allowFiles)
                        HelpText("Files from the PC wait on the notch's shelf. Nothing is saved until you drag it out or choose Save to…")
                        Toggle("Keep the PC's companion up to date", isOn: $autoUpdate)
                        HStack {
                            Button("Update now") { PCUpdater.shared.updateNow() }.disabled(status.state != .connected)
                            Text(status.updateText ?? updateSummary).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            Button("Open my PC's screen") { PCScreenViewer.shared.open() }
                            Button("Send files to the PC…") { PCFileTransfer.chooseAndSend() }
                        }
                        .disabled(status.state != .connected)
                        if let text = status.transferText {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(text).font(.caption)
                                if let fraction = status.transferFraction { ProgressView(value: fraction) }
                            }
                        }
                        if let received = status.lastReceived {
                            Button("Show \(received.lastPathComponent) in Finder") { NSWorkspace.shared.activateFileViewerSelecting([received]) }
                                .buttonStyle(.link)
                        }
                    } else {
                        HelpText("On the PC, right-click the companion's tray icon and choose “Pair a new Mac…”. It shows a six-digit code for two minutes.")
                        HStack {
                            TextField("Code from the PC", text: $code)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 160)
                                .onChange(of: code) { _, new in code = String(new.filter(\.isNumber).prefix(6)) }
                            Button(pairing ? "Pairing…" : "Pair") { pair() }
                                .disabled(code.count != 6 || host.isEmpty || pairing)
                        }
                        if let message { Text(message).font(.caption).foregroundStyle(.red) }
                    }
                } header: {
                    Text("Pairing")
                }

                if paired {
                    Section {
                        HStack {
                            Button("Lock") { confirming = .lock }
                            Button("Sleep") { confirming = .sleep }
                            Button("Restart") { confirming = .restart }
                            Button("Shut down") { confirming = .shutdown }
                        }
                        .disabled(status.state != .connected)
                    } header: {
                        Text("Power: the PC")
                    } footer: {
                        HelpText("A PC that is asleep or off can't be woken from here: Wake-on-LAN isn't set up. These commands also work the other way: the PC's tray menu can lock, sleep, restart or shut down this Mac.")
                    }
                }
            }
        }
        .navigationTitle("My PC")
        .confirmationDialog(confirmText, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible) {
            if let action = confirming {
                Button(action == .shutdown || action == .restart ? "\(action.rawValue.capitalized)" : "Yes", role: action == .lock ? nil : .destructive) { PCPower.sendToPC(action) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: enabled) { _, _ in PCLinkClient.shared.refresh() }
        .onChange(of: paused) { _, _ in PCLinkClient.shared.refresh() }
        .onChange(of: host) { _, _ in PCLinkClient.shared.refresh() }
        .onAppear { paired = PCLinkCredentials.load() != nil }
    }

    private func pair() {
        pairing = true
        message = nil
        PCLinkClient.shared.pair(host: host, code: code) { result in
            DispatchQueue.main.async {
                pairing = false
                switch result {
                case .success:
                    paired = true
                    code = ""
                case .failure(let error):
                    message = error.text
                }
            }
        }
    }

    private var confirmText: String {
        switch confirming {
        case .lock: String(localized: "Lock the PC?")
        case .sleep: String(localized: "Put the PC to sleep? It can't be woken from here.")
        case .restart: String(localized: "Restart the PC? Unsaved work on it may be lost.")
        case .shutdown: String(localized: "Shut the PC down? It can't be turned on from here.")
        case nil: ""
        }
    }

    private var statusText: String {
        switch status.state {
        case .off: String(localized: "Off")
        case .notPaired: String(localized: "Not paired yet")
        case .paused: String(localized: "Paused")
        case .connecting: String(localized: "Connecting…")
        case .connected: String(localized: "Connected to \(status.pcName)")
        case .failed(let reason): reason
        }
    }

    private var statusColor: Color {
        switch status.state {
        case .connected: .green
        case .connecting: .orange
        case .failed: .red
        default: .gray
        }
    }
}
