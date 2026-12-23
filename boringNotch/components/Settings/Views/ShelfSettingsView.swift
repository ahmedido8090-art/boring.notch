//
//  ShelfSettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import KeyboardShortcuts
import SwiftUI

struct ShelfSettingsView: View {
    @Default(.shelfTapToOpen) var shelfTapToOpen: Bool
    @Default(.quickShareProvider) var quickShareProvider
    @Default(.expandedDragDetection) var expandedDragDetection: Bool
    @Default(.clipboardHistoryEnabled) private var clipboardEnabled
    @Default(.clipboardMaxEntries) private var maxEntries
    @Default(.clipboardAutoClearMinutes) private var autoClearMinutes
    @StateObject private var quickShareService = QuickShareService.shared

    private var selectedProvider: QuickShareProvider? {
        quickShareService.availableProviders.first(where: { $0.id == quickShareProvider })
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .boringShelf) {
                    Text("Enable shelf")
                }
                Defaults.Toggle(key: .openShelfByDefault) {
                    Text("Open shelf by default if items are present")
                }
                Defaults.Toggle(key: .expandedDragDetection) {
                    Text("Expanded drag detection area")
                }
                .onChange(of: expandedDragDetection) {
                    NotificationCenter.default.post(
                        name: Notification.Name.expandedDragDetectionChanged,
                        object: nil
                    )
                }
                Defaults.Toggle(key: .copyOnDrag) {
                    Text("Copy items on drag")
                }
                Defaults.Toggle(key: .autoRemoveShelfItems) {
                    Text("Remove from shelf after dragging")
                }
                Defaults.Toggle(key: .reverseShelfOrdering) {
                    Text("Keep newer shelf items in front")
                }
            } header: {
                Text("General")
            }

            Section {
                Defaults.Toggle(key: .clipboardHistoryEnabled) { Text("Keep a clipboard history") }
                Group {
                    Stepper("Entries to keep: \(maxEntries)", value: $maxEntries, in: 10...200, step: 10)
                    Defaults.Toggle(key: .clipboardPersist) { Text("Remember history after quitting (encrypted)") }
                    Picker("Forget unpinned entries", selection: $autoClearMinutes) {
                        Text("Never").tag(0)
                        Text("After 5 minutes").tag(5)
                        Text("After 1 hour").tag(60)
                        Text("After 1 day").tag(1440)
                    }
                    Defaults.Toggle(key: .clipboardQuickPaste) { Text("Quick paste with ⌃⌥1–9") }
                    DisclosureGroup("Quick paste shortcuts") {
                        ForEach(Array(KeyboardShortcuts.Name.clipboardPaste.enumerated()), id: \.offset) { index, name in
                            KeyboardShortcuts.Recorder("Entry \(index + 1):", name: name)
                        }
                    }
                    ClipboardExcludedAppsView()
                    Button("Clear history", role: .destructive) { ClipboardHistory.shared.clear() }
                }
                .disabled(!clipboardEnabled)
            } header: {
                Text("Clipboard")
            } footer: {
                HelpText("Skips anything a password manager marks as secret. Right-click a card to pin it or clean it up. History is kept in memory unless you turn on remembering, which seals it with a key from your Keychain. Quick paste types ⌘V for you once macOS lets Boring Notch control the computer (Accessibility); until then it only copies.")
            }

            Section {
                Picker("Quick Share Service", selection: $quickShareProvider) {
                    ForEach(quickShareService.availableProviders, id: \.id) { provider in
                        HStack {
                            Group {
                                if let icon = quickShareService.icon(for: provider.id, size: 16) {
                                    Image(nsImage: icon)
                                        .resizable().scaledToFit()
                                } else {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .frame(width: 16, height: 16)
                            .foregroundColor(.accentColor)
                            Text(provider.id)
                        }
                        .tag(provider.id)
                    }
                }
                .pickerStyle(.menu)

                if let selectedProvider = selectedProvider {
                    HStack {
                        Group {
                            if let icon = quickShareService.icon(for: selectedProvider.id, size: 16) {
                                Image(nsImage: icon)
                                    .resizable().scaledToFit()
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        .frame(width: 16, height: 16)
                        .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Currently selected: \(selectedProvider.id)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("Files dropped on the shelf will be shared via this service")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                HStack {
                    Text("Quick Share")
                }
            } footer: {
                Text("Choose which service to use when sharing files from the shelf. Click the shelf button to select files, or drag files onto it to share immediately.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Shelf")
    }
}

/// Apps whose copies the clipboard history ignores.
private struct ClipboardExcludedAppsView: View {
    @Default(.clipboardExcludedApps) private var excluded

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Never record copies from")
                Spacer()
                Button("Add app…") { addApp() }
            }
            ForEach(excluded.sorted(), id: \.self) { bundleID in
                HStack {
                    Text(name(for: bundleID)).foregroundStyle(.secondary)
                    Spacer()
                    Button { excluded.remove(bundleID) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func name(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Exclude")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        excluded.insert(id)
    }
}
