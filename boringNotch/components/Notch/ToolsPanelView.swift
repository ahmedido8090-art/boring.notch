//
//  ToolsPanelView.swift
//  boringNotch
//
//  The Tools tab: a grid of labelled buttons for the things the notch can do, so they can be found
//  and tried without opening Settings. A feature that is switched off shows dimmed; tapping it turns it on.
//

import Defaults
import SwiftUI

struct ToolsPanelView: View {
    @StateObject private var model = SearchPanelModel()
    @Default(.featureFlagOverrides) private var overrides
    @ObservedObject private var battery = BatteryStatusViewModel.shared
    @ObservedObject private var watch = WatchBridge.shared
    @ObservedObject private var pc = PCLinkClient.shared.status
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.toolsOrder) private var order
    @Default(.toolsHidden) private var hidden
    @Default(.toolsWide) private var wide
    @State private var note: String?
    @State private var showPC = false
    @State private var jiggle = false

    private var editing: Bool { coordinator.isEditingLayout }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: [GridItem(.fixed(58), spacing: 8), GridItem(.fixed(58), spacing: 8)], spacing: 8) {
                        ForEach(NotchToolCatalog.arranged(order: order, hidden: hidden)) { tool in
                            tile(tool)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                )
                if showPC {
                    PCControlCard(onClose: { showPC = false })
                } else if let qr = model.qrImage {
                    QRResultCard(image: qr, onCopied: { model.flash = String(localized: "Copied") }, onClose: { model.qrImage = nil })
                }
            }
            Text(editing ? String(localized: "Drag a button onto another to move it. Use the badges to remove or widen it, and + to add more.")
                 : model.flash ?? note ?? String(localized: "Tap a dimmed button to turn that feature on."))
                .font(.caption2)
                .foregroundStyle(model.flash != nil || note != nil ? Color.effectiveAccent : .white.opacity(0.4))
                .lineLimit(1)
                .task(id: model.flash) {
                    guard model.flash != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    model.flash = nil
                }
        }
        .padding(.horizontal, 8)
        .onAppear { Defaults[.toolsTabSeen] = true }
    }

    @ViewBuilder
    private func tile(_ tool: NotchTool) -> some View {
        let isWide = wide.contains(tool.id)
        let base = ToolTile(tool: tool, live: NotchToolCatalog.isLive(tool), state: state(of: tool), width: isWide ? 216 : 104) { if !editing { tapped(tool) } }
        if editing {
            base
                .allowsHitTesting(false)
                .opacity(0.6)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                .overlay(alignment: .topLeading) {
                    editBadge("minus", .red, "Remove \(tool.title)") {
                        withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) { hidden.append(tool.id) }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    editBadge(isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", .gray, isWide ? "Make \(tool.title) narrow" : "Make \(tool.title) wide") {
                        withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) {
                            if isWide { wide.removeAll { $0 == tool.id } } else { wide.append(tool.id) }
                        }
                    }
                }
                .rotationEffect(.degrees(NotchAccessibility.reduceMotion ? 0 : (jiggle ? 0.6 : -0.6)))
                .onAppear {
                    guard !NotchAccessibility.reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 0.16).repeatForever(autoreverses: true)) { jiggle = true }
                }
                .draggable(tool.id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    let full = NotchToolCatalog.arranged(order: order, hidden: []).map(\.id)
                    withAnimation(NotchAccessibility.animation(.smooth(duration: 0.2))) { order = NotchToolCatalog.moved(full, id, before: tool.id) }
                    return true
                }
        } else {
            base
        }
    }

    private func editBadge(_ symbol: String, _ tint: Color, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 16, height: 16).background(Circle().fill(tint))
                .overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .offset(x: -3, y: -3)
        .accessibilityLabel(label)
    }

    /// A few words under the title for buttons that show state.
    private func state(of tool: NotchTool) -> String? { NotchToolRunner.state(of: tool, battery: battery, watch: watch, pc: pc) }

    private func tapped(_ tool: NotchTool) {
        NotchToolRunner.run(tool, model: model, battery: battery, pc: pc,
                            note: { note = $0 }, showPC: { withAnimation(.smooth(duration: 0.25)) { showPC = true } })
    }

}

private struct ToolTile: View {
    let tool: NotchTool
    let live: Bool
    let state: String?
    var width: CGFloat = 104
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                Text(tool.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                Text(state ?? tool.hint)
                    .font(.system(size: 8))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            .frame(width: width, height: 58)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovering ? 0.2 : 0.11)))
            .overlay(alignment: .topTrailing) {
                if !live {
                    Image(systemName: "plus.circle.fill").font(.system(size: 10)).foregroundStyle(Color.effectiveAccent).padding(4)
                }
            }
            .opacity(live ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .onHover { hovering = $0 }
        .accessibilityLabel(tool.title)
        .accessibilityHint(live ? tool.hint : String(localized: "Turns this feature on"))
    }
}
