//
//  HomeWidgets.swift
//  boringNotch
//
//  The widgets on the notch's home tab: which ones, in what order and at what size. The open notch has a fixed width, so a
//  widget's size is a width class (small, medium, large) chosen from the ones its kind allows, and the row must fit the
//  width. This file is the model and its rules (pure, tested); HomeWidgetStrip draws and edits them.
//

import CoreGraphics
import Defaults
import Foundation

enum WidgetSize: Int, Codable, CaseIterable, Comparable, Defaults.Serializable {
    case small, medium, large

    static func < (a: WidgetSize, b: WidgetSize) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .small: String(localized: "Small")
        case .medium: String(localized: "Medium")
        case .large: String(localized: "Large")
        }
    }
}

/// What a widget is. A Tools button can be a widget too (`tool:<id>`).
struct WidgetKind: Hashable, Codable, Defaults.Serializable, RawRepresentable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }

    static let music = WidgetKind(rawValue: "music")
    static let calendar = WidgetKind(rawValue: "calendar")
    static let mirror = WidgetKind(rawValue: "mirror")
    static let pc = WidgetKind(rawValue: "pc")
    static func tool(_ id: String) -> WidgetKind { WidgetKind(rawValue: "tool:" + id) }

    var toolID: String? { rawValue.hasPrefix("tool:") ? String(rawValue.dropFirst(5)) : nil }
}

struct WidgetPlacement: Codable, Equatable, Identifiable, Defaults.Serializable {
    var kind: WidgetKind
    var size: WidgetSize
    var id: String { kind.rawValue }
}

enum HomeWidgets {
    /// Room for widgets inside the open notch, and the gap between them.
    static let budget: CGFloat = 578  // 640 less the notch's side padding
    static let spacing: CGFloat = 10

    /// Tools that can't work as a widget (they show their result inside the Tools tab).
    static let toolsWithoutWidget: Set<String> = ["qr-make", "pc"]

    static func allowedSizes(for kind: WidgetKind) -> [WidgetSize] {
        switch kind {
        case .music: [.small, .medium, .large]
        case .calendar, .mirror: [.small, .medium]
        case .pc: [.small, .medium]
        default: [.small, .medium]
        }
    }

    static func width(of kind: WidgetKind, _ size: WidgetSize) -> CGFloat {
        switch (kind, size) {
        case (.music, .small): 290  // the compact player
        case (.music, .medium): 353
        case (.music, .large): 468
        case (.calendar, .small): 150
        case (.calendar, _): 215
        case (.mirror, .small): 100
        case (.mirror, _): 150
        case (.pc, .small): 96
        case (.pc, _): 215
        case (_, .small): 96  // a tool button
        default: 215
        }
    }

    static func totalWidth(_ list: [WidgetPlacement]) -> CGFloat {
        guard !list.isEmpty else { return 0 }
        return list.reduce(0) { $0 + width(of: $1.kind, $1.size) } + spacing * CGFloat(list.count - 1)
    }

    static func fits(_ list: [WidgetPlacement]) -> Bool { totalWidth(list) <= budget }

    /// The smallest size at which `kind` fits next to what is already there, or nil when there is no room.
    static func sizeForAdding(_ kind: WidgetKind, to list: [WidgetPlacement]) -> WidgetSize? {
        guard !list.contains(where: { $0.kind == kind }) else { return nil }
        return allowedSizes(for: kind).first { fits(list + [WidgetPlacement(kind: kind, size: $0)]) }
    }

    /// The list with `kind` added at `size`, shrinking the widgets already there (widest first) as far as needed. nil if even that can't fit.
    static func adding(_ kind: WidgetKind, _ size: WidgetSize, to list: [WidgetPlacement]) -> [WidgetPlacement]? {
        guard !list.contains(where: { $0.kind == kind }), allowedSizes(for: kind).contains(size) else { return nil }
        var result = list
        let new = WidgetPlacement(kind: kind, size: size)
        while !fits(result + [new]) {
            guard let index = result.indices.filter({ result[$0].size > (allowedSizes(for: result[$0].kind).first ?? .small) })
                .max(by: { width(of: result[$0].kind, result[$0].size) < width(of: result[$1].kind, result[$1].size) }) else { return nil }
            result[index].size = allowedSizes(for: result[index].kind).last { $0 < result[index].size } ?? .small
        }
        return result + [new]
    }

    /// The next size for a widget when its resize button is pressed: the next larger one that fits, otherwise back to the smallest.
    static func resized(_ list: [WidgetPlacement], id: String) -> [WidgetPlacement] {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return list }
        let sizes = allowedSizes(for: list[index].kind)
        var result = list
        let larger = sizes.filter { $0 > list[index].size }
        for candidate in larger {
            result[index].size = candidate
            if fits(result) { return result }
        }
        result[index].size = sizes.first ?? .small
        return result
    }

    static func removed(_ list: [WidgetPlacement], id: String) -> [WidgetPlacement] { list.filter { $0.id != id } }

    /// Moves a widget to `index` (clamped).
    static func moved(_ list: [WidgetPlacement], id: String, to index: Int) -> [WidgetPlacement] {
        guard let from = list.firstIndex(where: { $0.id == id }) else { return list }
        var result = list
        let item = result.remove(at: from)
        result.insert(item, at: min(max(0, index), result.count))
        return result
    }

    /// Where a dragged widget now belongs: the number of the other widgets whose middle lies left of the dragged widget's middle.
    static func insertionIndex(dragging id: String, centerX: CGFloat, in list: [WidgetPlacement]) -> Int {
        var x: CGFloat = 0
        var index = 0
        for item in list {
            let w = width(of: item.kind, item.size)
            if item.id != id, x + w / 2 < centerX { index += 1 }
            x += w + spacing
        }
        return index
    }

    /// The left edge of each widget in the row.
    static func origins(_ list: [WidgetPlacement]) -> [String: CGFloat] {
        var x: CGFloat = 0
        var out: [String: CGFloat] = [:]
        for item in list {
            out[item.id] = x
            x += width(of: item.kind, item.size) + spacing
        }
        return out
    }

    /// What the row held before widgets existed: music, then calendar and mirror in their saved order, each only if it was switched on.
    static func migrated(order: [HomeModule], calendar: Bool, mirror: Bool) -> [WidgetPlacement] {
        var list: [WidgetPlacement] = []
        for module in HomeLayout.normalized(order) {
            switch module {
            case .music: list.append(.init(kind: .music, size: .medium))
            case .calendar where calendar: list.append(.init(kind: .calendar, size: .medium))
            case .mirror where mirror: list.append(.init(kind: .mirror, size: .small))
            default: break
            }
        }
        // Old rows were sized by the space left; make sure the result fits.
        while !fits(list), let last = list.indices.last(where: { list[$0].size > (allowedSizes(for: list[$0].kind).first ?? .small) }) {
            list[last].size = WidgetSize(rawValue: list[last].size.rawValue - 1) ?? .small
        }
        return list
    }

    /// A repaired copy of a stored list: unknown sizes snapped to an allowed one, duplicates dropped, shrunk until it fits.
    static func repaired(_ list: [WidgetPlacement]) -> [WidgetPlacement] {
        var seen = Set<String>()
        var result = list.filter { seen.insert($0.id).inserted }.map { item -> WidgetPlacement in
            var item = item
            let allowed = allowedSizes(for: item.kind)
            if !allowed.contains(item.size) { item.size = allowed.last { $0 < item.size } ?? allowed.first ?? .small }
            return item
        }
        while !fits(result) {
            if let index = result.indices.last(where: { result[$0].size > (allowedSizes(for: result[$0].kind).first ?? .small) }) {
                result[index].size = allowedSizes(for: result[index].kind).last { $0 < result[index].size } ?? .small
            } else {
                result.removeLast()
            }
        }
        return result
    }

    /// Whether the row should show this widget at all right now (the mirror needs a running camera).
    static func isShown(_ kind: WidgetKind, cameraRunning: Bool) -> Bool { kind != .mirror || cameraRunning }
}

extension Defaults.Keys {
    /// nil until the layout is first edited: then the old module settings decide (see `HomeWidgetsStore`).
    static let homeWidgets = Key<[WidgetPlacement]?>("homeWidgets", default: nil)
    /// Tabs taken out of the tab bar in edit mode (Home can't be).
    static let hiddenTabs = Key<[NotchTab]>("hiddenTabs", default: [])
}

/// The current list, with the old settings kept in step so other parts of the app (settings pages, the camera button) still agree.
enum HomeWidgetsStore {
    static var current: [WidgetPlacement] {
        if let stored = Defaults[.homeWidgets] { return HomeWidgets.repaired(stored) }
        return HomeWidgets.migrated(order: Defaults[.homeModuleOrder], calendar: Defaults[.showCalendar], mirror: Defaults[.showMirror])
    }

    static func save(_ list: [WidgetPlacement]) {
        let list = HomeWidgets.repaired(list)
        Defaults[.homeWidgets] = list
        let hasCalendar = list.contains { $0.kind == .calendar }, hasMirror = list.contains { $0.kind == .mirror }
        if Defaults[.showCalendar] != hasCalendar { Defaults[.showCalendar] = hasCalendar }
        if Defaults[.showMirror] != hasMirror { Defaults[.showMirror] = hasMirror }
    }

    /// The Calendar or Webcam settings switched the old flag: reflect it in the widget list.
    static func flagChanged() {
        var list = current
        let wantsCalendar = Defaults[.showCalendar], wantsMirror = Defaults[.showMirror]
        for (kind, wanted) in [(WidgetKind.calendar, wantsCalendar), (WidgetKind.mirror, wantsMirror)] {
            let has = list.contains { $0.kind == kind }
            if wanted, !has, let size = HomeWidgets.sizeForAdding(kind, to: list) { list.append(.init(kind: kind, size: size)) }
            if !wanted, has { list = HomeWidgets.removed(list, id: kind.rawValue) }
        }
        if list != current || Defaults[.homeWidgets] != nil { Defaults[.homeWidgets] = HomeWidgets.repaired(list) }
    }
}
