//
//  HomeWidgetStrip.swift
//  boringNotch
//
//  The home tab's row of widgets, and the editor for it. Edit mode (the pencil beside the gear) dims the widgets and puts a
//  remove badge and a size button on each; drag one sideways to move it; the gear becomes a + that opens the gallery.
//

import Defaults
import SwiftUI

struct HomeWidgetStrip: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    let camera: CameraModel
    @Default(.homeWidgets) private var stored
    @Default(.showCalendar) private var legacyCalendar
    @Default(.showMirror) private var legacyMirror
    let albumArtNamespace: Namespace.ID
    let horizontalMediaGestureFeedback: CGFloat
    @Binding var isHoveringMusicArea: Bool

    @State private var working: [WidgetPlacement] = []
    @State private var draggingID: String?
    @State private var dragStart: CGFloat = 0
    @State private var dragTranslation: CGFloat = 0
    @State private var jiggle = false

    private let rowHeight: CGFloat = 128

    private var cameraRunning: Bool { camera.cameraAvailable && camera.isSessionRunning }

    var body: some View {
        ZStack {
            if coordinator.isEditingLayout {
                if coordinator.showWidgetGallery {
                    HomeWidgetGallery(working: $working, onChange: commit)
                        .transition(.opacity)
                } else {
                    editor.transition(.opacity)
                }
            } else {
                viewer.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { if coordinator.isEditingLayout { working = HomeWidgetsStore.current } }
        .onChange(of: coordinator.isEditingLayout) { _, editing in
            if editing { working = HomeWidgetsStore.current } else { draggingID = nil }
        }
        .onChange(of: legacyCalendar) { _, _ in HomeWidgetsStore.flagChanged() }
        .onChange(of: legacyMirror) { _, _ in HomeWidgetsStore.flagChanged() }
        .animation(NotchAccessibility.animation(.smooth(duration: 0.25)), value: coordinator.showWidgetGallery)
    }

    // MARK: Normal

    private var viewer: some View {
        let shown = HomeWidgetsStore.current.filter { HomeWidgets.isShown($0.kind, cameraRunning: cameraRunning) }
        return Group {
            if shown.isEmpty {
                Text("Nothing here yet. Tap the pencil to add widgets.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, minHeight: rowHeight)
            } else {
                HStack(alignment: .top, spacing: HomeWidgets.spacing) {
                    ForEach(shown) { item in
                        content(of: item, editing: false)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .id(stored?.map(\.id).joined() ?? "default")
    }

    // MARK: Editing

    private var editor: some View {
        let origins = HomeWidgets.origins(working)
        let total = HomeWidgets.totalWidth(working)
        return ZStack(alignment: .topLeading) {
            if working.isEmpty {
                Text("Nothing here. Tap + to add widgets.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .frame(width: HomeWidgets.budget, height: rowHeight)
            }
            ForEach(working) { item in
                let width = HomeWidgets.width(of: item.kind, item.size)
                let isDragging = draggingID == item.id
                let x = isDragging ? dragStart + dragTranslation : (origins[item.id] ?? 0)
                editable(item, width: width, dragging: isDragging)
                    .offset(x: x)
                    .zIndex(isDragging ? 1 : 0)
                    .animation(isDragging ? nil : NotchAccessibility.animation(.smooth(duration: 0.25)), value: x)
            }
        }
        .coordinateSpace(name: "widgetRow")
        .frame(width: max(total, 1), height: rowHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .onAppear {
            guard !NotchAccessibility.reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.16).repeatForever(autoreverses: true)) { jiggle = true }
        }
    }

    private func editable(_ item: WidgetPlacement, width: CGFloat, dragging: Bool) -> some View {
        let sizes = HomeWidgets.allowedSizes(for: item.kind)
        return ZStack {
            content(of: item, editing: true)
                .frame(width: width, height: rowHeight, alignment: .top)
                .opacity(0.5)
                .allowsHitTesting(false)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(dragging ? 0.8 : 0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            Color.clear
                .contentShape(Rectangle())
                .gesture(dragGesture(for: item))
            VStack {
                HStack {
                    badge("minus", tint: .red) {
                        withAnimation(NotchAccessibility.animation(.smooth(duration: 0.25))) {
                            working = HomeWidgets.removed(working, id: item.id)
                            commit()
                        }
                    }
                    Spacer()
                    if sizes.count > 1 {
                    Button {
                        withAnimation(NotchAccessibility.animation(.smooth(duration: 0.25))) {
                            working = HomeWidgets.resized(working, id: item.id)
                            commit()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.left.and.right").font(.system(size: 8, weight: .bold))
                            Text(String(item.size.title.prefix(1))).font(.system(size: 9, weight: .bold))
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(.black.opacity(0.85)))
                        .overlay(Capsule().stroke(.white.opacity(0.4)))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2).padding(.trailing, 2)
                    .accessibilityLabel("Resize, now \(item.size.title)")
                    }
                }
                Spacer()
            }
            .padding(2)
        }
        .frame(width: width, height: rowHeight)
        .rotationEffect(.degrees(dragging || NotchAccessibility.reduceMotion ? 0 : (jiggle ? 0.7 : -0.7)), anchor: .center)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title(of: item.kind))
    }

    private func badge(_ symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(tint))
                .overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .offset(x: -3, y: -3)
        .accessibilityLabel("Remove")
    }

    private func dragGesture(for item: WidgetPlacement) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("widgetRow"))
            .onChanged { gesture in
                if draggingID == nil {
                    draggingID = item.id
                    dragStart = HomeWidgets.origins(working)[item.id] ?? 0
                }
                guard draggingID == item.id else { return }
                dragTranslation = gesture.translation.width
                let center = dragStart + dragTranslation + HomeWidgets.width(of: item.kind, item.size) / 2
                let target = HomeWidgets.insertionIndex(dragging: item.id, centerX: center, in: working)
                if working.firstIndex(where: { $0.id == item.id }) != target {
                    withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) {
                        working = HomeWidgets.moved(working, id: item.id, to: target)
                    }
                }
            }
            .onEnded { _ in
                withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) {
                    draggingID = nil
                    dragTranslation = 0
                }
                commit()
            }
    }

    private func commit() { HomeWidgetsStore.save(working) }

    private func title(of kind: WidgetKind) -> String { HomeWidgetCatalog.title(of: kind) }

    // MARK: Contents

    @ViewBuilder
    private func content(of item: WidgetPlacement, editing: Bool) -> some View {
        let width = HomeWidgets.width(of: item.kind, item.size)
        switch item.kind {
        case .music:
            Group {
                if item.size == .small {
                    CompactHomeView(albumArtNamespace: albumArtNamespace, horizontalMediaGestureFeedback: horizontalMediaGestureFeedback)
                } else {
                    MusicPlayerView(albumArtNamespace: albumArtNamespace, horizontalMediaGestureFeedback: horizontalMediaGestureFeedback,
                                    isHoveringMusicArea: $isHoveringMusicArea)
                }
            }
            .frame(width: width)
        case .calendar:
            CalendarView()
                .frame(width: width)
                .onHover { vm.isHoveringCalendar = $0 }
                .environmentObject(vm)
        case .mirror:
            if editing && !cameraRunning {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.1))
                    .overlay(Image(systemName: "web.camera").font(.system(size: 22)).foregroundStyle(.white.opacity(0.6)))
                    .frame(width: width, height: width * 0.75)
            } else {
                CameraPreviewView(camera: camera).scaledToFit().frame(width: width)
            }
        case .pc:
            PCWidgetView(size: item.size).frame(width: width)
        default:
            if let id = item.kind.toolID, let tool = NotchToolCatalog.all.first(where: { $0.id == id }) {
                ToolWidgetView(tool: tool, size: item.size).frame(width: width)
            }
        }
    }
}

/// Names and symbols for everything that can be a widget.
enum HomeWidgetCatalog {
    static func title(of kind: WidgetKind) -> String {
        switch kind {
        case .music: String(localized: "Music player")
        case .calendar: String(localized: "Calendar")
        case .mirror: String(localized: "Mirror")
        case .pc: String(localized: "My PC")
        default: kind.toolID.flatMap { id in NotchToolCatalog.all.first { $0.id == id }?.title } ?? kind.rawValue
        }
    }

    static func symbol(of kind: WidgetKind) -> String {
        switch kind {
        case .music: "music.note"
        case .calendar: "calendar"
        case .mirror: "web.camera"
        case .pc: "display"
        default: kind.toolID.flatMap { id in NotchToolCatalog.all.first { $0.id == id }?.symbol } ?? "square"
        }
    }

    /// Every kind that can be placed.
    static var all: [WidgetKind] {
        [.music, .calendar, .mirror, .pc] + NotchToolCatalog.all.map(\.id).filter { !HomeWidgets.toolsWithoutWidget.contains($0) }.map { WidgetKind.tool($0) }
    }
}

/// What can be added: the widgets not on the row yet, and any tab that was taken out of the tab bar.
struct HomeWidgetGallery: View {
    @Binding var working: [WidgetPlacement]
    let onChange: () -> Void
    @Default(.hiddenTabs) private var hiddenTabs

    private var available: [WidgetKind] { HomeWidgetCatalog.all.filter { kind in !working.contains { $0.kind == kind } } }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Add to your notch").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(HomeWidgets.fits(working) ? "" : "").font(.caption2)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(48), spacing: 8), GridItem(.fixed(48), spacing: 8)], spacing: 8) {
                    ForEach(hiddenTabs) { tab in
                        chip(title: String(localized: "\(tab.title) tab"), symbol: tab.symbol, note: nil, enabled: true) {
                            hiddenTabs.removeAll { $0 == tab }
                        }
                    }
                    ForEach(available, id: \.rawValue) { kind in
                        let size = HomeWidgets.sizeForAdding(kind, to: working)
                        chip(title: HomeWidgetCatalog.title(of: kind), symbol: HomeWidgetCatalog.symbol(of: kind),
                             note: size == nil ? String(localized: "No room") : nil, enabled: size != nil) {
                            guard let size else { return }
                            withAnimation(NotchAccessibility.animation(.smooth(duration: 0.25))) {
                                working.append(.init(kind: kind, size: size))
                                onChange()
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            Text(available.contains { HomeWidgets.sizeForAdding($0, to: working) == nil } ? String(localized: "Greyed-out ones need room: shrink or remove something first.") : String(localized: "Tap one to add it. Press + again to go back."))
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .top)
    }

    private func chip(title: String, symbol: String, note: String?, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    Text(note ?? String(localized: "Add")).font(.system(size: 8)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 120, height: 48, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.11)))
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .foregroundStyle(.white)
    }
}

/// The My PC widget: a small status tile, or a card with the main actions.
struct PCWidgetView: View {
    let size: WidgetSize
    @ObservedObject private var status = PCLinkClient.shared.status

    var body: some View {
        if size == .small {
            Button(action: open) {
                VStack(spacing: 4) {
                    Image(systemName: "display").font(.system(size: 20, weight: .medium))
                    Text("My PC").font(.system(size: 10, weight: .semibold))
                    Text(statusText).font(.system(size: 8)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 80)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.11)))
            }
            .buttonStyle(.plain).foregroundStyle(.white)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(status.state == .connected ? Color.green : .gray).frame(width: 8, height: 8)
                    Text(status.pcName.isEmpty ? "My PC" : status.pcName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Text(statusText).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                    action("Screen", "display") { PCScreenViewer.shared.open() }
                    action("Send files", "paperplane") { PCFileTransfer.chooseAndSend() }
                    action("Lock", "lock") { PCPower.sendToPC(.lock) }
                    action("Settings", "gearshape") { SettingsWindowController.shared.show(tab: .pc) }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.11)))
        }
    }

    private var connected: Bool { status.state == .connected }

    private var statusText: String {
        switch status.state {
        case .connected: return status.roundTripMs.map { "\(Int($0.rounded())) ms" } ?? "Connected"
        case .connecting: return "Connecting…"
        case .paused: return "Paused"
        case .notPaired: return "Not paired"
        case .off: return "Off"
        case .failed: return "Can't reach it"
        }
    }

    private func open() {
        if connected { PCScreenViewer.shared.open() } else { SettingsWindowController.shared.show(tab: .pc) }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10))
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.12)))
            .opacity(connected || title == "Settings" ? 1 : 0.4)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .disabled(!connected && title != "Settings")
    }
}

/// A Tools button placed on the home tab.
struct ToolWidgetView: View {
    let tool: NotchTool
    let size: WidgetSize
    @StateObject private var model = SearchPanelModel()
    @ObservedObject private var battery = BatteryStatusViewModel.shared
    @ObservedObject private var watch = WatchBridge.shared
    @ObservedObject private var pc = PCLinkClient.shared.status
    @State private var note: String?

    var body: some View {
        let live = NotchToolCatalog.isLive(tool)
        Button {
            NotchToolRunner.run(tool, model: model, battery: battery, pc: pc, note: { note = $0 }, showPC: {})
        } label: {
            VStack(spacing: 5) {
                Image(systemName: tool.symbol).font(.system(size: size == .small ? 20 : 24, weight: .medium)).symbolRenderingMode(.hierarchical)
                Text(tool.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                Text(model.flash ?? note ?? NotchToolRunner.state(of: tool, battery: battery, watch: watch, pc: pc) ?? tool.hint)
                    .font(.system(size: 8)).foregroundStyle(.white.opacity(0.55)).lineLimit(size == .small ? 1 : 2).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 80)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.11)))
            .opacity(live ? 1 : 0.55)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .accessibilityLabel(tool.title)
    }
}
