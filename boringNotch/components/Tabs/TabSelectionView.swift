//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    var id: NotchViews { view }
    let label: String
    let icon: String
    let view: NotchViews
}

/// Home always; Shelf, Tasks and Search only while their features are on, in the order chosen in Layout settings.
var tabs: [TabModel] {
    // Tools is the way to find everything else, so it is always there.
    var available: Set<NotchTab> = [.home, .tools]
    if Defaults[.boringShelf] { available.insert(.shelf) }
    if Defaults[.tasksEnabled] { available.insert(.tasks) }
    if FeatureFlag.universalSearch.isEnabled { available.insert(.search) }
    available.subtract(Defaults[.hiddenTabs])
    return HomeLayout.visibleTabs(order: Defaults[.tabOrder], available: available).map { tab in
        TabModel(label: tab.title, icon: tab.symbol, view: tab.notchView)
    }
}

extension NotchTab {
    var notchView: NotchViews {
        switch self {
        case .home: .home
        case .shelf: .shelf
        case .tasks: .tasks
        case .search: .search
        case .tools: .tools
        }
    }
}

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var tasks = TaskManager.shared
    @Default(.toolsTabSeen) private var toolsSeen
    @Default(.hiddenTabs) private var hiddenTabs
    @Default(.tabOrder) private var tabOrder
    @Namespace var animation
    // Edit mode: remove with the badge, move by dragging.
    @State private var widths: [NotchViews: CGFloat] = [:]
    @State private var draggingTab: NotchViews?
    @State private var dragStart: CGFloat = 0
    @State private var dragTranslation: CGFloat = 0

    private func origin(of view: NotchViews, in list: [TabModel]) -> CGFloat {
        var x: CGFloat = 0
        for tab in list {
            if tab.view == view { return x }
            x += widths[tab.view] ?? 0
        }
        return x
    }

    private func tab(for view: NotchViews) -> NotchTab? { NotchTab.allCases.first { $0.notchView == view } }

    private func drag(_ model: TabModel) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("tabBar"))
            .onChanged { gesture in
                let list = tabs
                if draggingTab == nil {
                    draggingTab = model.view
                    dragStart = origin(of: model.view, in: list)
                }
                guard draggingTab == model.view else { return }
                dragTranslation = gesture.translation.width
                let center = dragStart + dragTranslation + (widths[model.view] ?? 0) / 2
                var x: CGFloat = 0
                var target = 0
                for other in list {
                    let w = widths[other.view] ?? 0
                    if other.view != model.view, x + w / 2 < center { target += 1 }
                    x += w
                }
                guard let tabValue = tab(for: model.view), tabValue != .home, let current = list.firstIndex(where: { $0.view == model.view }), current != target else { return }
                var visible = list.compactMap { tab(for: $0.view) }
                visible.remove(at: current)
                visible.insert(tabValue, at: max(1, min(target, visible.count)))  // Home stays first
                let rest = HomeLayout.normalized(tabOrder).filter { !visible.contains($0) }
                withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) { tabOrder = visible + rest }
            }
            .onEnded { _ in
                withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) {
                    draggingTab = nil
                    dragTranslation = 0
                }
            }
    }

    var body: some View {
        let list = tabs
        HStack(spacing: 0) {
            ForEach(list) { tab in
                    TabButton(label: tab.label, icon: tab.icon, selected: coordinator.currentView == tab.view, compact: tabs.count > 4) {
                        withAnimation(NotchAccessibility.animation(.smooth)) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if tab.view == .tasks, tasks.pendingPrompt != nil, Defaults[.tasksShowBadge] {
                            Circle().fill(Color.orange).frame(width: 7, height: 7).offset(x: -2, y: 4)
                        }
                        // A dot on Tools until it has been opened once, so the new buttons get noticed.
                        if tab.view == .tools, !toolsSeen {
                            Circle().fill(Color.effectiveAccent).frame(width: 7, height: 7).offset(x: -2, y: 4)
                        }
                    }
                    .frame(height: 26)
                    .background(GeometryReader { proxy in Color.clear.onAppear { widths[tab.view] = proxy.size.width }.onChange(of: proxy.size.width) { _, w in widths[tab.view] = w } })
                    .overlay {
                        if coordinator.isEditingLayout, tab.view != .home {
                            Color.clear.contentShape(Rectangle()).gesture(drag(tab))
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if coordinator.isEditingLayout, tab.view != .home, let value = self.tab(for: tab.view) {
                            Button {
                                withAnimation(NotchAccessibility.animation(.smooth)) {
                                    hiddenTabs.append(value)
                                    if coordinator.currentView == tab.view { coordinator.currentView = .home }
                                }
                            } label: {
                                Image(systemName: "minus").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white)
                                    .frame(width: 12, height: 12).background(Circle().fill(Color.red))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove the \(tab.label) tab")
                        }
                    }
                    .offset(x: draggingTab == tab.view ? dragStart + dragTranslation - origin(of: tab.view, in: list) : 0)
                    .zIndex(draggingTab == tab.view ? 1 : 0)
                    .foregroundStyle(tab.view == coordinator.currentView ? .white : .gray)
                    .background {
                        if tab.view == coordinator.currentView {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                        } else {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                                .hidden()
                        }
                    }
            }
        }
        .coordinateSpace(name: "tabBar")
        .clipShape(Capsule())
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel(camera: CameraModel()))
}
