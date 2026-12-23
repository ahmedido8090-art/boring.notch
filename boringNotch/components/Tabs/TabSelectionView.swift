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
    var available: Set<NotchTab> = [.home]
    if Defaults[.boringShelf] { available.insert(.shelf) }
    if Defaults[.tasksEnabled] { available.insert(.tasks) }
    if FeatureFlag.universalSearch.isEnabled { available.insert(.search) }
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
        }
    }
}

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var tasks = TaskManager.shared
    @Namespace var animation
    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                    TabButton(label: tab.label, icon: tab.icon, selected: coordinator.currentView == tab.view) {
                        withAnimation(NotchAccessibility.animation(.smooth)) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if tab.view == .tasks, tasks.pendingPrompt != nil, Defaults[.tasksShowBadge] {
                            Circle().fill(Color.orange).frame(width: 7, height: 7).offset(x: -2, y: 4)
                        }
                    }
                    .frame(height: 26)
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
        .clipShape(Capsule())
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel(camera: CameraModel()))
}
