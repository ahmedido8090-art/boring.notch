//
//  HomeLayout.swift
//  boringNotch
//
//  What the open notch shows and in what order: the modules on the home tab,
//  the tabs themselves, which tab it opens on, and named presets that bundle
//  all of that so a whole arrangement can be switched in one tap.
//

import Defaults
import Foundation

enum HomeModule: String, CaseIterable, Identifiable, Codable, Defaults.Serializable {
    case music, calendar, mirror

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: String(localized: "Music player")
        case .calendar: String(localized: "Calendar")
        case .mirror: String(localized: "Mirror")
        }
    }

    var symbol: String {
        switch self {
        case .music: "music.note"
        case .calendar: "calendar"
        case .mirror: "web.camera"
        }
    }
}

enum NotchTab: String, CaseIterable, Identifiable, Codable, Defaults.Serializable {
    case home, shelf, tasks, search, tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: String(localized: "Home")
        case .shelf: String(localized: "Shelf")
        case .tasks: String(localized: "Tasks")
        case .search: String(localized: "Search")
        case .tools: String(localized: "Tools")
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .shelf: "tray.fill"
        case .tasks: "checklist"
        case .search: "magnifyingglass"
        case .tools: "square.grid.2x2.fill"
        }
    }
}

/// A saved arrangement.
struct LayoutPreset: Codable, Equatable, Identifiable, Defaults.Serializable {
    var id: String
    var name: String
    var homeOrder: [HomeModule]
    var tabOrder: [NotchTab]
    var defaultTab: NotchTab
    var showCalendar: Bool
    var showMirror: Bool
    var compact: Bool
    /// The widget row. Optional so presets saved before widgets existed still decode (they use the old module fields).
    var widgets: [WidgetPlacement]?

    static let standard = LayoutPreset(
        id: "standard", name: String(localized: "Standard"),
        homeOrder: HomeModule.allCases, tabOrder: NotchTab.allCases, defaultTab: .home,
        showCalendar: true, showMirror: true, compact: false, widgets: nil)

    static let listening = LayoutPreset(
        id: "listening", name: String(localized: "Listening"),
        homeOrder: [.music, .calendar, .mirror], tabOrder: [.home, .shelf, .tasks, .search], defaultTab: .home,
        showCalendar: false, showMirror: false, compact: false, widgets: nil)

    static let work = LayoutPreset(
        id: "work", name: String(localized: "Work"),
        homeOrder: [.calendar, .music, .mirror], tabOrder: [.tasks, .home, .shelf, .search], defaultTab: .tasks,
        showCalendar: true, showMirror: false, compact: false, widgets: nil)

    static let builtIn: [LayoutPreset] = [.standard, .listening, .work]
}

enum HomeLayout {
    /// Repairs a stored list: drops duplicates and appends anything missing, so a key written by
    /// an older build (before a module or tab existed) still shows everything.
    static func normalized<T: CaseIterable & Hashable>(_ order: [T]) -> [T] {
        var seen = Set<T>()
        let kept = order.filter { seen.insert($0).inserted }
        return kept + T.allCases.filter { !seen.contains($0) }
    }

    /// The home modules to draw, in order. Music is always there; the others obey their switches.
    static func visibleModules(order: [HomeModule], calendar: Bool, mirror: Bool) -> [HomeModule] {
        normalized(order).filter { module in
            switch module {
            case .music: true
            case .calendar: calendar
            case .mirror: mirror
            }
        }
    }

    /// The tab bar's contents: the stored order, limited to what is available. Home is always kept.
    static func visibleTabs(order: [NotchTab], available: Set<NotchTab>) -> [NotchTab] {
        let allowed = available.union([.home])
        return normalized(order).filter { allowed.contains($0) }
    }

    /// The tab to land on: the preferred one if it is shown, otherwise home.
    static func landingTab(preferred: NotchTab, visible: [NotchTab]) -> NotchTab {
        visible.contains(preferred) ? preferred : .home
    }

    static func moved<T: Equatable>(_ list: [T], _ item: T, by delta: Int) -> [T] {
        guard let index = list.firstIndex(of: item), list.indices.contains(index + delta) else { return list }
        var result = list
        result.swapAt(index, index + delta)
        return result
    }

    /// A short phrase for the preset list.
    static func summary(of preset: LayoutPreset) -> String {
        let modules = visibleModules(order: preset.homeOrder, calendar: preset.showCalendar, mirror: preset.showMirror)
            .map(\.title).joined(separator: " · ")
        return modules + " — " + String(localized: "opens on \(preset.defaultTab.title)")
    }
}

extension Defaults.Keys {
    static let homeModuleOrder = Key<[HomeModule]>("homeModuleOrder", default: HomeModule.allCases)
    static let tabOrder = Key<[NotchTab]>("tabOrder", default: NotchTab.allCases)
    static let defaultTab = Key<NotchTab>("defaultTab", default: .home)
    static let customLayoutPresets = Key<[LayoutPreset]>("customLayoutPresets", default: [])
}
