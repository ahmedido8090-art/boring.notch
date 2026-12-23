//
//  NotificationSettingsView.swift
//  boringNotch
//
import AppKit
import Defaults
import SwiftUI

private struct NotificationApp: Identifiable {
    let bundleID: String
    let name: String

    var id: String { bundleID }
}

struct NotificationSettingsView: View {
    @Default(.notificationLiveActivity) private var notificationLiveActivity
    @Default(.notificationsFromAllApps) private var notificationsFromAllApps
    @Default(.notificationDisplayDuration) private var displayDuration
    @Default(.notificationAnimationSpeed) private var animationSpeed
    @Default(.notificationFocusBehavior) private var focusBehavior
    @Default(.notificationHideContentApps) private var hideContentApps
    @ObservedObject private var notificationManager = SystemNotificationManager.shared
    @Default(.notificationAllowedApps) private var allowedApps
    @Default(.deviceBanners) private var deviceBanners
    @Default(.notificationCopyCodes) private var copyCodes
    @Default(.notificationCodeClearSeconds) private var codeClearSeconds
    @State private var isAccessibilityAuthorized = true

    private var selectedApps: [NotificationApp] {
        allowedApps
            .map { NotificationApp(bundleID: $0, name: displayName(for: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var watcherStatusText: String {
        guard notificationLiveActivity else { return "Off." }
        guard notificationManager.accessibilityGranted else {
            return "Not mirroring: macOS has no Accessibility permission for the helper. Native banners are shown instead. Re-enable it in System Settings → Privacy & Security → Accessibility (this resets whenever the app is re-signed, e.g. after an update or rebuild)."
        }
        guard notificationManager.watcherRunning else { return "Not watching yet — retrying automatically." }
        if let last = notificationManager.lastMirroredAt {
            return "Watching. Last notification mirrored \(last.formatted(.relative(presentation: .named)))."
        }
        return "Watching."
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .notificationLiveActivity) {
                    Text("Show notifications in the notch")
                }

                Defaults.Toggle(key: .notificationDrop) {
                    Text("Water-drop animation")
                }
                .disabled(!notificationLiveActivity)

                HStack {
                    Text("Show for")
                    Slider(value: $displayDuration, in: 3...12, step: 1)
                    Text("\(Int(displayDuration))s")
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }
                .disabled(!notificationLiveActivity)

                Button("Send test notification") {
                    SystemNotificationManager.shared.showTest()
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(watcherStatusText)
                    Text("Requires \(AccessibilityPermission.displayName). Only visible banners are mirrored. If the notch can't show a banner, the native one is left alone.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .deviceBanners) {
                    Text("Show when a device connects")
                }
                Group {
                    Defaults.Toggle(key: .deviceLowBattery) { Text("Warn at 20% and 10% battery, and when fully charged") }
                    Defaults.Toggle(key: .deviceChime) { Text("Play a chime that matches the device") }
                    Defaults.Toggle(key: .deviceRememberVolume) { Text("Remember the volume for each output") }
                }
                .disabled(!deviceBanners)
                Button("Send test device banner") {
                    DeviceConnectionMonitor.shared.showTest()
                }
            } header: {
                Text("Devices")
            } footer: {
                Text("AirPods, Bluetooth speakers and USB headsets, with battery levels where the device reports them. Tap a device banner to pick the sound output. Battery is checked every 5 minutes while a Bluetooth device is connected; earbuds in their case aren't connected, so the case can't be watched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Defaults.Toggle(key: .notificationCopyCodes) {
                    SettingLabel("Copy verification codes", info: "A one-time code in a notification goes on the clipboard and shows as a chip in the banner. It's marked as concealed, so clipboard history skips it.")
                }
                Picker("Clear the code after", selection: $codeClearSeconds) {
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("Never").tag(0)
                }
                .disabled(!copyCodes)
                Button("Send test code notification") {
                    SystemNotificationManager.shared.showTest(
                        app: "Messages", bundleID: "com.apple.MobileSMS", title: "Bank",
                        body: "Your verification code is 482910. Don't share it.")
                }
            } header: {
                Text("Verification codes")
            }

            Section("Animation") {
                Defaults.Toggle(key: .notificationTint) {
                    Text("Tint with the app's colour")
                }
                Defaults.Toggle(key: .notificationRipple) {
                    SettingLabel("Ripple when the drop lands", info: "Each app gets its own waveform: soft rings for chats, a swell for mail, a wave for work tools. Skipped with Reduce Motion.")
                }
                HStack {
                    Text("Speed")
                    Slider(value: $animationSpeed, in: 0.5...2, step: 0.25)
                    Text(String(format: "%.2g×", animationSpeed))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
                Defaults.Toggle(key: .notificationHaptic) {
                    Text("Haptic tap when the drop lands")
                }
                Defaults.Toggle(key: .notificationSound) {
                    Text("Soft sound when the drop lands")
                }
                Defaults.Toggle(key: .notificationMusicInterplay) {
                    Text("Pulse the visualizer and tuck away lyrics")
                }
            }
            .disabled(!notificationLiveActivity)

            Section {
                Picker("When a Focus is on", selection: $focusBehavior) {
                    ForEach(NotificationFocusBehavior.allCases) { Text($0.localizedName).tag($0) }
                }
            } header: {
                Text("Focus")
            } footer: {
                Group {
                    switch notificationManager.isFocused {
                    case .some(true): Text("A Focus is on right now.")
                    case .some(false): Text("No Focus is on right now. \"Show quietly\" hides the text and skips sound and haptics.")
                    case .none: Text("Can't read your Focus status yet. Grant Full Disk Access to BoringNotchXPCHelper in System Settings → Privacy & Security.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .disabled(!notificationLiveActivity)

            Section {
                Defaults.Toggle(key: .notificationHideAllContent) {
                    Text("Always hide the text")
                }
                Defaults.Toggle(key: .notificationHideWhenMirroring) {
                    Text("Hide the text while a display is mirrored")
                }
                ForEach(hideContentApps.sorted(), id: \.self) { bundleID in
                    HStack {
                        appIcon(for: bundleID)
                            .resizable().scaledToFit()
                            .frame(width: 20, height: 20)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        Text(displayName(for: bundleID))
                        Spacer()
                        Button("Remove", role: .destructive) { hideContentApps.remove(bundleID) }
                            .buttonStyle(.borderless)
                    }
                }
                Button {
                    chooseApplication(into: .hide)
                } label: {
                    Label("Hide text for an app…", systemImage: "plus")
                }
            } header: {
                Text("Privacy")
            } footer: {
                Text("Hidden notifications show only the app name. Hovering the pill reveals the text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!notificationLiveActivity)

            if !isAccessibilityAuthorized {
                Section {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: AccessibilityPermission.systemImageName)
                            .font(.title)
                            .foregroundStyle(Color.effectiveAccent)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(AccessibilityPermission.displayName) Required")
                                .font(.headline)
                            Text("Grant \(AccessibilityPermission.displayName) to mirror notification banners.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Grant Access") {
                            Task {
                                let granted = await MediaKeyInterceptor.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                                isAccessibilityAuthorized = granted
                            }
                        }
                    }
                }
            }

            Section {
                Defaults.Toggle(key: .notificationsFromAllApps) {
                    Text("From all apps")
                }
                .disabled(!notificationLiveActivity)

                if !notificationsFromAllApps {
                    if selectedApps.isEmpty {
                        Text("No apps selected")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(selectedApps) { app in
                            HStack {
                                appIcon(for: app.bundleID)
                                    .resizable().scaledToFit()
                                    .frame(width: 20, height: 20)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))

                                Text(app.name)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    allowedApps.remove(app.bundleID)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    Button {
                        chooseApplication()
                    } label: {
                        Label("Add Application…", systemImage: "plus")
                    }
                }
            } header: {
                Text("Apps")
            } footer: {
                if !notificationsFromAllApps {
                    Text("Only selected apps are mirrored. Add applications from your Mac; no preset app list is used.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!notificationLiveActivity)
        }
        .formStyle(.grouped)
        .navigationTitle("Notifications")
        .task {
            isAccessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)) { notification in
            if let granted = notification.userInfo?["granted"] as? Bool {
                isAccessibilityAuthorized = granted
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                isAccessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
            }
        }
        .onChange(of: allowedApps) { _, _ in
            SystemNotificationManager.shared.updateFilter()
        }
        .onChange(of: notificationsFromAllApps) { _, _ in
            SystemNotificationManager.shared.updateFilter()
        }
    }

    private enum AppTarget { case allow, hide }

    private func chooseApplication(into target: AppTarget = .allow) {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["app"]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.begin { response in
            guard response == .OK else { return }
            let bundleIDs = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            guard !bundleIDs.isEmpty else { return }
            DispatchQueue.main.async {
                switch target {
                case .allow: allowedApps.formUnion(bundleIDs)
                case .hide: hideContentApps.formUnion(bundleIDs)
                }
            }
        }
    }

    private func displayName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let name = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        else {
            return bundleID
        }
        return name
    }
}
