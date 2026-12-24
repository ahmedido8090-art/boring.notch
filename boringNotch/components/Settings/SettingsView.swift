//
//  SettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Sparkle
import SwiftUI
import SwiftUIIntrospect

enum SettingsTab: String, CaseIterable, Identifiable {
    case overview
    case general
    case notch
    case appearance
    case layout
    case feel
    case extras
    case comfort
    case watch
    case pc
    case features
    case accessibility
    case media
    case visualizer
    case calendar
    case shelf
    case mirror
    case battery
    case osd
    case notifications
    case tasks
    case buddy
    case activities
    case shortcuts
    case diagnostics
    case about

    enum Icon {
        case system(String)
        case custom(String)
    }

    var id: Self { self }

    /// Sidebar grouping: a few headed sections read as far less to take in than 17 flat rows.
    enum Group: CaseIterable {
        case essentials, looks, features, wellbeing, system

        var title: LocalizedStringKey? {
            switch self {
            case .essentials: nil
            case .looks: "Look & feel"
            case .features: "Features"
            case .wellbeing: "Comfort & extras"
            case .system: "System"
            }
        }

        var tabs: [SettingsTab] {
            switch self {
            case .essentials: [.overview, .general, .features]
            case .looks: [.notch, .appearance, .layout, .feel]
            case .features: [.media, .visualizer, .notifications, .shelf, .tasks, .calendar, .activities, .mirror, .buddy]
            case .wellbeing: [.comfort, .watch, .pc, .extras]
            case .system: [.battery, .osd, .shortcuts, .accessibility, .diagnostics, .about]
            }
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .general: "General"
        case .notch: "Notch"
        case .appearance: "Appearance"
        case .layout: "Layout"
        case .feel: "Haptics, sound & motion"
        case .extras: "Utilities"
        case .comfort: "Eyes & screen"
        case .watch: "Apple Watch"
        case .pc: "My PC"
        case .features: "Feature switches"
        case .accessibility: "Accessibility"
        case .media: "Media"
        case .visualizer: "Visualizer"
        case .calendar: "Calendar"
        case .shelf: "Shelf"
        case .mirror: "Mirror"
        case .battery: "Battery"
        case .osd: "OSD"
        case .notifications: "Notifications"
        case .tasks: "Tasks"
        case .buddy: "Buddy"
        case .activities: "Activities"
        case .shortcuts: "Shortcuts"
        case .diagnostics: "Diagnostics"
        case .about: "About"
        }
    }

    var icon: Icon {
        switch self {
        case .overview: .system("square.grid.2x2")
        case .general: .system("gear")
        case .notch: .custom("notch")
        case .appearance: .system("paintbrush")
        case .layout: .system("rectangle.3.group")
        case .feel: .system("hand.tap")
        case .extras: .system("wrench.and.screwdriver")
        case .comfort: .system("eye")
        case .watch: .system("applewatch")
        case .pc: .system("display")
        case .features: .system("switch.2")
        case .accessibility: .system("accessibility")
        case .media: .system("play.rectangle")
        case .visualizer: .system("waveform")
        case .calendar: .system("calendar")
        case .shelf: .system("tray.and.arrow.down")
        case .mirror: .system("video")
        case .battery: .system("battery.100.bolt")
        case .osd: .system("dial.medium.fill")
        case .notifications: .system("bell.badge")
        case .tasks: .system("checklist")
        case .buddy: .system("face.smiling")
        case .activities: .system("sparkles")
        case .shortcuts: .system("keyboard")
        case .diagnostics: .system("stethoscope")
        case .about: .system("info.circle")
        }
    }
}

struct SettingsView: View {
    @State private var selectedTab: SettingsTab = .overview
    /// A page requested before the window existed; used once, when the view appears.
    static var pendingTab: SettingsTab?
    @State private var query = ""
    @State private var accentColorUpdateTrigger = UUID()

    let updaterController: SPUStandardUpdaterController?
    let camera: CameraModel

    init(updaterController: SPUStandardUpdaterController? = nil, camera: CameraModel) {
        self.updaterController = updaterController
        self.camera = camera
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedTab) {
                ForEach(SettingsTab.Group.allCases, id: \.self) { group in
                    if let title = group.title {
                        Section(title) { ForEach(group.tabs) { tabItem($0) } }
                    } else {
                        Section { ForEach(group.tabs) { tabItem($0) } }
                    }
                }
            }
            .listStyle(SidebarListStyle())
            .environment(\.defaultMinListRowHeight, 34)
            .tint(.effectiveAccent)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 230, ideal: 250, max: 300)
            .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
        } detail: {
            Group {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    SettingsSearchResultsView(query: query, onOpen: open)
                } else {
                    tabContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("")
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 860, idealWidth: 980, minHeight: 560, idealHeight: 700)
        .background(Color(NSColor.windowBackgroundColor))
        .tint(.effectiveAccent)
        .id(accentColorUpdateTrigger)
        .onAppear {
            if let tab = Self.pendingTab { selectedTab = tab; Self.pendingTab = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettingsTab)) { note in
            if let raw = note.userInfo?["tab"] as? String, let tab = SettingsTab(rawValue: raw) { selectedTab = tab; Self.pendingTab = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .accentColorChanged)) { _ in
            accentColorUpdateTrigger = UUID()
        }
        #if DEBUG
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.boringNotch.debugOpenSettingsTab"))) { note in
            if let raw = note.userInfo?["tab"] as? String, let tab = SettingsTab(rawValue: raw) { selectedTab = tab }
        }
        #endif
    }

    private func open(_ tab: SettingsTab) {
        query = ""
        selectedTab = tab
    }

    @ViewBuilder
    private var tabContent: some View {
                switch selectedTab {
                case .overview:
                    SettingsOverviewView(onOpen: open)
                case .general:
                    GeneralSettings()
                case .notch:
                    NotchSettingsView()
                case .appearance:
                    AppearanceSettingsView()
                case .layout:
                    LayoutSettingsView()
                case .feel:
                    FeelSettingsView()
                case .extras:
                    ExtrasSettingsView()
                case .comfort:
                    ComfortSettingsView()
                case .watch:
                    WatchSettingsView()
                case .pc:
                    PCSettingsView()
                case .features:
                    FeatureSwitchesView()
                case .accessibility:
                    AccessibilitySettingsView()
                case .media:
                    MediaSettingsView()
                case .visualizer:
                    VisualizerSettingsView()
                case .notifications:
                    NotificationSettingsView()
                case .tasks:
                    TasksSettingsView()
                case .buddy:
                    BuddySettingsView()
                case .activities:
                    ActivitiesSettingsView()
                case .calendar:
                    CalendarSettings()
                case .osd:
                    OSDSettings()
                case .battery:
                    BatterySettingsView()
                case .shelf:
                    ShelfSettingsView()
                case .mirror:
                    WebcamSettingsView(camera: camera)
                case .shortcuts:
                    ShortcutsSettingsView()
                case .diagnostics:
                    DiagnosticsView()
                case .about:
                    if let controller = updaterController {
                        AboutView(updaterController: controller)
                    } else {
                        // Fallback with a default controller
                        AboutView(
                            updaterController: SPUStandardUpdaterController(
                                startingUpdater: false, updaterDelegate: nil,
                                userDriverDelegate: nil))
                    }
                }
    }

    private func tabItem(_ tab: SettingsTab) -> some View {
        Label {
            Text(tab.title).font(.system(size: 14, weight: .medium))
        } icon: {
            switch tab.icon {
            case .system(let imageName):
                Image(systemName: imageName)

            case .custom(let imageName):
                Image(imageName)
            }
        }
        .tag(tab)
    }
}
