//
//  CustomizeView.swift
//  boringNotch
//
//  The window behind the + in the notch's edit mode: everything that can be put on the notch, in one place. Home widgets
//  (with the sizes that fit), Tools buttons, and the tab bar. Changes show on the notch straight away.
//

import AppKit
import Defaults
import SwiftUI

@MainActor
final class CustomizeWindowController {
    static let shared = CustomizeWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 580), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = String(localized: "Customize the notch")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: CustomizeView().preferredColorScheme(.dark))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct CustomizeView: View {
    enum Part: String, CaseIterable, Identifiable {
        case home, tools, tabs
        var id: String { rawValue }
        var title: String {
            switch self {
            case .home: String(localized: "Home tab")
            case .tools: String(localized: "Tools tab")
            case .tabs: String(localized: "Tab bar")
            }
        }
    }

    @State private var part: Part = .home
    @Default(.homeWidgets) private var stored
    @Default(.toolsHidden) private var toolsHidden
    @Default(.toolsWide) private var toolsWide
    @Default(.hiddenTabs) private var hiddenTabs
    @Default(.tabOrder) private var tabOrder

    private var list: [WidgetPlacement] { stored.map(HomeWidgets.repaired) ?? HomeWidgetsStore.current }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Picker("", selection: $part) { ForEach(Part.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 360)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 16)
            Divider()
            ScrollView {
                switch part {
                case .home: homePart
                case .tools: toolsPart
                case .tabs: tabsPart
                }
            }
        }
        .frame(minWidth: 720, minHeight: 440)
    }

    private var subtitle: String {
        switch part {
        case .home: String(localized: "What the Home tab shows. Add a widget, pick its size, or take it away. You can also drag things around in the notch itself.")
        case .tools: String(localized: "The buttons on the Tools tab. Hide the ones you don't use, or make some wider.")
        case .tabs: String(localized: "The tabs along the top of the notch.")
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 320), spacing: 12)]

    // MARK: Home tab

    private var homePart: some View {
        let used = HomeWidgets.totalWidth(list)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: min(1, Double(used / HomeWidgets.budget)))
                Text("Room used: \(Int(used)) of \(Int(HomeWidgets.budget))").font(.caption).foregroundStyle(.secondary)
            }
            sectionTitle("Widgets")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach([WidgetKind.music, .calendar, .mirror, .pc], id: \.rawValue) { widgetCard($0) }
            }
            sectionTitle("Tools buttons on the Home tab")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(HomeWidgetCatalog.all.filter { $0.toolID != nil }, id: \.rawValue) { widgetCard($0) }
            }
        }
        .padding(20)
    }

    private func widgetCard(_ kind: WidgetKind) -> some View {
        let placed = list.first { $0.kind == kind }
        let addSizes = HomeWidgets.allowedSizes(for: kind).filter { HomeWidgets.adding(kind, $0, to: list) != nil }
        return card(symbol: HomeWidgetCatalog.symbol(of: kind), title: HomeWidgetCatalog.title(of: kind), detail: detail(of: kind), on: placed != nil) {
            if let placed {
                Menu(placed.size.title) {
                    ForEach(HomeWidgets.allowedSizes(for: kind), id: \.self) { size in
                        let candidate = list.map { $0.kind == kind ? WidgetPlacement(kind: kind, size: size) : $0 }
                        Button(size.title) { HomeWidgetsStore.save(candidate) }.disabled(!HomeWidgets.fits(candidate))
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                Button("Remove", role: .destructive) { HomeWidgetsStore.save(HomeWidgets.removed(list, id: kind.rawValue)) }.buttonStyle(.borderless).fixedSize()
            } else if addSizes.isEmpty {
                Text("Remove something first").font(.caption).foregroundStyle(.secondary).fixedSize()
            } else {
                Menu("Add") {
                    ForEach(addSizes, id: \.self) { size in
                        Button(HomeWidgets.fits(list + [WidgetPlacement(kind: kind, size: size)]) ? size.title : String(localized: "\(size.title) (others shrink)")) {
                            if let updated = HomeWidgets.adding(kind, size, to: list) { HomeWidgetsStore.save(updated) }
                        }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
        }
    }

    private func detail(of kind: WidgetKind) -> String {
        switch kind {
        case .music: String(localized: "Now playing, with controls")
        case .calendar: String(localized: "This week and what's next")
        case .mirror: String(localized: "Your camera, when it's on")
        case .pc: String(localized: "Your PC: status, screen, files")
        default: kind.toolID.flatMap { id in NotchToolCatalog.all.first { $0.id == id }?.hint } ?? ""
        }
    }

    // MARK: Tools tab

    private var toolsPart: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(NotchToolCatalog.all) { tool in
                let shown = !toolsHidden.contains(tool.id)
                card(symbol: tool.symbol, title: tool.title, detail: tool.hint, on: shown) {
                    if shown {
                        Toggle("Wide", isOn: Binding(get: { toolsWide.contains(tool.id) }, set: { on in
                            toolsWide.removeAll { $0 == tool.id }
                            if on { toolsWide.append(tool.id) }
                        })).toggleStyle(.checkbox).controlSize(.small)
                        Button("Hide") { toolsHidden.append(tool.id) }.buttonStyle(.borderless)
                    } else {
                        Button("Show") { toolsHidden.removeAll { $0 == tool.id } }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(20)
    }

    // MARK: Tab bar

    private var tabsPart: some View {
        let order = HomeLayout.normalized(tabOrder)
        return VStack(spacing: 8) {
            ForEach(order) { tab in
                let shown = tab == .home || !hiddenTabs.contains(tab)
                card(symbol: tab.symbol, title: tab.title, detail: tab == .home ? String(localized: "Always shown") : "", on: shown) {
                    Button { tabOrder = HomeLayout.moved(order, tab, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(order.first == tab).buttonStyle(.borderless)
                    Button { tabOrder = HomeLayout.moved(order, tab, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(order.last == tab).buttonStyle(.borderless)
                    if tab != .home {
                        if shown { Button("Hide") { hiddenTabs.append(tab) }.buttonStyle(.borderless) } else { Button("Show") { hiddenTabs.removeAll { $0 == tab } }.buttonStyle(.borderless) }
                    }
                }
            }
        }
        .padding(20)
    }

    // MARK: Pieces

    private func sectionTitle(_ text: LocalizedStringKey) -> some View { Text(text).font(.headline) }

    private func card<Actions: View>(symbol: String, title: String, detail: String, on: Bool, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).frame(width: 28).foregroundStyle(on ? Color.effectiveAccent : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) { actions() }.fixedSize()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(on ? 0.1 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.effectiveAccent.opacity(0.5) : .clear))
    }
}
