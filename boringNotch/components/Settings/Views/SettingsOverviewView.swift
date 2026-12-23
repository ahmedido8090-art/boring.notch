//
//  SettingsOverviewView.swift
//  boringNotch
//
//  The settings home page: what's new, a switch for every feature that has
//  one, and a jump to its settings. Also the page search results render on.
//

import Defaults
import SwiftUI

struct SettingsOverviewView: View {
    let onOpen: (SettingsTab) -> Void
    @ObservedObject private var recent = RecentSettingChanges.shared
    @State private var message: String?
    @State private var confirmingImport = false

    var body: some View {
        Form {
            let lately = recent.changes.prefix(4).compactMap { change in
                FeatureCatalog.features.first { $0.id == change.id }.map { ($0, change.date) }
            }
            if !lately.isEmpty {
                Section {
                    ForEach(lately, id: \.0.id) { feature, date in
                        FeatureRow(feature: feature, onOpen: onOpen, caption: date.formatted(.relative(presentation: .named)))
                    }
                } header: {
                    Text("Recently changed")
                }
            }
            let news = FeatureCatalog.whatsNew
            if !news.isEmpty {
                Section {
                    ForEach(news) { FeatureRow(feature: $0, onOpen: onOpen) }
                    Button("Show the what's-new tour") {
                        NotificationCenter.default.post(name: .showFeatureTour, object: nil, userInfo: ["whatsNew": true])
                    }
                } header: {
                    Text("What's new")
                }
            }
            ForEach(FeatureEntry.Group.allCases) { group in
                let items = FeatureCatalog.features.filter { $0.group == group }
                Section {
                    ForEach(items) { FeatureRow(feature: $0, onOpen: onOpen) }
                } header: {
                    Text(group.title)
                }
            }
            Section {
                HStack {
                    Button("Export settings…") { SettingsTools.exportToFile() }
                    Button("Import settings…") { confirmingImport = true }
                        .confirmationDialog("Replace your settings with a backup?", isPresented: $confirmingImport) {
                            Button("Choose a backup…", role: .destructive) {
                                if let count = SettingsTools.importFromFile() {
                                    message = String(localized: "Imported \(count) settings.")
                                } else {
                                    message = String(localized: "Couldn't read that file.")
                                }
                            }
                        } message: {
                            Text("Settings in the file overwrite the ones you have now. Export first if you might want them back.")
                        }
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
            } header: {
                Text("Back up")
            } footer: {
                HelpText("Saves your preferences to a file you can restore on another Mac. Remembered data (device volumes, battery history, clipboard, tasks) isn't included.")
            }
        }
        .navigationTitle("Overview")
        .onAppear { RecentSettingChanges.shared.start() }
    }
}

struct SettingsSearchResultsView: View {
    let query: String
    let onOpen: (SettingsTab) -> Void

    var body: some View {
        let results = FeatureCatalog.search(query)
        Form {
            Section {
                if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(results) { FeatureRow(feature: $0, onOpen: onOpen) }
                }
            } header: {
                Text("Results")
            }
        }
        .navigationTitle("Search")
    }
}

private struct FeatureRow: View {
    let feature: FeatureEntry
    let onOpen: (SettingsTab) -> Void
    var caption: String?
    @State private var confirmingReset = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: feature.symbol)
                .font(.system(size: 15))
                .foregroundStyle(Color.effectiveAccent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title)
                Text(caption ?? feature.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let master = feature.master {
                MasterSwitch(key: master)
            }
            Button {
                onOpen(feature.tab)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .help("Open settings")
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpen(feature.tab) }
        .contextMenu {
            if SettingsTools.canReset(feature.id) {
                Button("Reset \(feature.title) to defaults…", role: .destructive) { confirmingReset = true }
            }
        }
        .confirmationDialog("Reset \(feature.title)?", isPresented: $confirmingReset) {
            Button("Reset", role: .destructive) { SettingsTools.reset(feature: feature.id) }
        } message: {
            let count = SettingsTools.resetCount(feature: feature.id)
            Text("\(count) settings go back to their defaults. Your data isn't touched.")
        }
    }
}

/// A switch bound to one boolean preference.
private struct MasterSwitch: View {
    @Default private var isOn: Bool

    init(key: Defaults.Key<Bool>) {
        _isOn = Default(key)
    }

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
    }
}
