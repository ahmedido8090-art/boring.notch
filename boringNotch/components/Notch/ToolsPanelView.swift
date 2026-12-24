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
    @State private var note: String?
    @State private var showPC = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: [GridItem(.fixed(58), spacing: 8), GridItem(.fixed(58), spacing: 8)], spacing: 8) {
                        ForEach(NotchToolCatalog.all) { tool in
                            ToolTile(tool: tool, live: NotchToolCatalog.isLive(tool) , state: state(of: tool)) { tapped(tool) }
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                )
                if showPC {
                    PCControlCard(onClose: { withAnimation(.smooth(duration: 0.2)) { showPC = false } })
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                } else if let qr = model.qrImage {
                    QRResultCard(image: qr, onCopied: { model.flash = String(localized: "Copied") }, onClose: { model.qrImage = nil })
                }
            }
            Text(model.flash ?? note ?? String(localized: "Tap a dimmed button to turn that feature on."))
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
            .frame(width: 104, height: 58)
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
