//
//  LayoutSettingsView.swift
//  boringNotch
//
//  Arrange the open notch: the order of the home modules, the tabs and which one
//  opens first, and presets that switch the whole arrangement in one tap.
//

import Defaults
import SwiftUI

struct LayoutSettingsView: View {
    @Default(.homeModuleOrder) private var moduleOrder
    @Default(.tabOrder) private var tabOrder
    @Default(.defaultTab) private var defaultTab
    @Default(.customLayoutPresets) private var customPresets
    @Default(.showCalendar) private var showCalendar
    @Default(.showMirror) private var showMirror
    @Default(.compactMode) private var compact
    @State private var newName = ""
    @State private var deleting: LayoutPreset?
    @State private var confirmingReset = false

    private var presets: [LayoutPreset] { LayoutPreset.builtIn + customPresets }

    private var current: LayoutPreset {
        LayoutPreset(id: "current", name: "", homeOrder: HomeLayout.normalized(moduleOrder), tabOrder: HomeLayout.normalized(tabOrder),
                     defaultTab: defaultTab, showCalendar: showCalendar, showMirror: showMirror, compact: compact)
    }

    private func matches(_ preset: LayoutPreset) -> Bool {
        var a = current; a.id = preset.id; a.name = preset.name
        var b = preset; b.homeOrder = HomeLayout.normalized(b.homeOrder); b.tabOrder = HomeLayout.normalized(b.tabOrder)
        return a == b
    }

    var body: some View {
        Form {
            Section {
                ForEach(presets) { preset in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(preset.name)
                                if matches(preset) { customBadge(text: "In use") }
                            }
                            Text(HomeLayout.summary(of: preset)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Use") { apply(preset) }.disabled(matches(preset))
                        if customPresets.contains(where: { $0.id == preset.id }) {
                            Button { deleting = preset } label: { Image(systemName: "trash") }
                        }
                    }
                    .buttonStyle(.borderless)
                }
                HStack {
                    TextField("Name for the current layout", text: $newName)
                    Button("Save") { saveCurrent() }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Presets")
            } footer: {
                HelpText("A preset keeps the module order, tab order, opening tab and which modules are on. Save the current arrangement to come back to it.")
            }

            Section {
                ForEach(moduleOrder.isEmpty ? HomeModule.allCases : HomeLayout.normalized(moduleOrder)) { module in
                    reorderRow(symbol: module.symbol, title: module.title, items: HomeLayout.normalized(moduleOrder), item: module) { moduleOrder = $0 } trailing: {
                        switch module {
                        case .music: Text("Always on").font(.caption).foregroundStyle(.secondary)
                        case .calendar: Toggle("", isOn: $showCalendar).labelsHidden()
                        case .mirror: Toggle("", isOn: $showMirror).labelsHidden()
                        }
                    }
                }
            } header: {
                Text("Home tab")
            } footer: {
                HelpText("Left to right, top of this list first. The mirror only appears while the camera is available.")
            }

            Section {
                ForEach(HomeLayout.normalized(tabOrder)) { tab in
                    reorderRow(symbol: tab.symbol, title: tab.title, items: HomeLayout.normalized(tabOrder), item: tab) { tabOrder = $0 } trailing: {
                        if tab == .home { Text("Always shown").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Picker("Open on", selection: $defaultTab) {
                    ForEach(NotchTab.allCases.filter { $0 != .search }) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Tabs")
            } footer: {
                HelpText("Tabs whose feature is switched off don't appear. If the tab you open on isn't available, Home is used.")
            }

            Section {
                Toggle(isOn: $compact) {
                    SettingLabel("Compact player only", info: "Swaps the open notch for a smaller player with no tabs, calendar or mirror.")
                }
                Button("Back to the standard layout…", role: .destructive) { confirmingReset = true }
                    .disabled(matches(.standard))
            }
        }
        .navigationTitle("Layout")
        .confirmationDialog("Go back to the standard layout?", isPresented: $confirmingReset) {
            Button("Reset", role: .destructive) { apply(.standard) }
        } message: {
            Text("Module order, tab order, the opening tab and the calendar, mirror and compact switches return to their defaults. Presets you saved are kept.")
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let deleting { customPresets.removeAll { $0.id == deleting.id } }
                deleting = nil
            }
        }
    }

    private func reorderRow<T: Equatable, Trailing: View>(symbol: String, title: String, items: [T], item: T, set: @escaping ([T]) -> Void,
                                                          @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Color.effectiveAccent)
            Text(title)
            Spacer()
            trailing()
            Button { withAnimation(NotchAccessibility.animation(.smooth)) { set(HomeLayout.moved(items, item, by: -1)) } } label: { Image(systemName: "chevron.up") }
                .disabled(items.first == item)
            Button { withAnimation(NotchAccessibility.animation(.smooth)) { set(HomeLayout.moved(items, item, by: 1)) } } label: { Image(systemName: "chevron.down") }
                .disabled(items.last == item)
        }
        .buttonStyle(.borderless)
    }

    private func apply(_ preset: LayoutPreset) {
        moduleOrder = HomeLayout.normalized(preset.homeOrder)
        tabOrder = HomeLayout.normalized(preset.tabOrder)
        defaultTab = preset.defaultTab
        showCalendar = preset.showCalendar
        showMirror = preset.showMirror
        compact = preset.compact
    }

    private func saveCurrent() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        var preset = current
        preset.id = UUID().uuidString
        preset.name = name
        customPresets.append(preset)
        newName = ""
    }
}
