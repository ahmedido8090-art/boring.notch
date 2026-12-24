//
//  ShelfItemView.swift
//  boringNotch
//
//  Created by Alexander on 2025-09-24.
//

import SwiftUI
import AppKit
import Defaults

struct ShelfView: View {
    let dropInteraction: DropInteractionState
    let animation: Animation?
    @StateObject var shelfState = ShelfStateViewModel.shared
    @Default(.shelfMode) private var shelfMode

    private let spacing: CGFloat = 8

    private var displayedItems: [ShelfItem] {
        Defaults[.reverseShelfOrdering] ? Array(shelfState.items.reversed()) : shelfState.items
    }

    var body: some View {
        @Bindable var interaction = dropInteraction

        ShelfQuickLookHost { quickLookService in
            HStack(spacing: 12) {
                if !dropInteraction.copyPathExpanded {
                    FileShareView(dropInteraction: dropInteraction)
                        .aspectRatio(1, contentMode: .fit)
                }
                if Defaults[.dropZoneCopyPath] {
                    // With files dropped on it, this zone grows over the shelf panel to show its
                    // labelled actions, then shrinks back when you're done.
                    CopyPathDropView(dropInteraction: dropInteraction)
                        .frame(maxWidth: dropInteraction.copyPathExpanded ? .infinity : 92)
                }
                if Defaults[.pcLinkEnabled], !dropInteraction.copyPathExpanded {
                    PCDropView(dropInteraction: dropInteraction)
                        .frame(width: 92)
                }
                if !dropInteraction.copyPathExpanded {
                    panel(quickLookService: quickLookService)
                        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $interaction.dragDetectorTargeting) { providers in
                            handleDrop(providers: providers)
                        }
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: dropInteraction.copyPathExpanded)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !ShelfSelectionModel.shared.isDragging else { return false }
        dropInteraction.dropEvent = true
        shelfMode = "files"
        NotificationCenter.default.post(name: .buddyReact, object: nil, userInfo: ["kind": "file"])
        shelfState.load(providers)
        return true
    }

    /// Files / Clipboard, a tiny pill in the panel's corner.
    private var modeSwitcher: some View {
        HStack(spacing: 2) {
            ForEach([("files", "tray.full.fill"), ("downloads", "arrow.down.circle.fill"), ("clipboard", "list.clipboard.fill")], id: \.0) { mode, symbol in
                Button { withAnimation(.smooth(duration: 0.2)) { shelfMode = mode } } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 18)
                        .foregroundStyle(shelfMode == mode ? Color.black : .white.opacity(0.7))
                        .background(Capsule().fill(shelfMode == mode ? Color.white.opacity(0.9) : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.12)))
        .padding(8)
    }

    private func panel(quickLookService: QuickLookService) -> some View {
        RoundedRectangle(cornerRadius: 16)
            .stroke(
                dropInteraction.dragDetectorTargeting
                    ? Color.accentColor.opacity(0.9)
                    : Color.white.opacity(0.1),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
            )
            .overlay {
                ZStack {
                    ShelfBackgroundInteractionView()
                    Group {
                        switch shelfMode {
                        case "clipboard": ClipboardShelfView()
                        case "downloads": DownloadsShelfView()
                        default: content(quickLookService: quickLookService)
                        }
                    }
                    .padding()
                    .padding(.top, shelfMode == "files" ? 0 : 20)
                }
                .overlay(alignment: .topTrailing) { modeSwitcher }
                .overlay(alignment: .topLeading) { if shelfMode == "clipboard" { ClipboardSearchField() } }
            }
            .transaction { transaction in
                transaction.animation = animation
            }
    }

    private func content(quickLookService: QuickLookService) -> some View {
        @Bindable var interaction = dropInteraction

        return Group {
            if shelfState.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down")
                        .symbolVariant(.fill)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white, .gray)
                        .imageScale(.large)

                    Text("Drop files here")
                        .foregroundStyle(.gray)
                        .font(.system(.title3, design: .rounded))
                        .fontWeight(.medium)
                }
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: spacing) {
                        ForEach(displayedItems) { item in
                            ShelfItemView(
                                item: item,
                                quickLookService: quickLookService,
                                dropInteraction: dropInteraction
                            )
                        }
                    }
                }
                .padding(-spacing)
                .scrollIndicators(.never)
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $interaction.dragDetectorTargeting) { providers in
                    handleDrop(providers: providers)
                }
            }
        }
        .onAppear {
            shelfState.cleanupInvalidItems()
        }
    }
}

private struct ShelfBackgroundInteractionView: NSViewRepresentable {
    func makeNSView(context: Context) -> BackgroundView {
        BackgroundView()
    }

    func updateNSView(_ nsView: BackgroundView, context: Context) {}

    static func dismantleNSView(_ nsView: BackgroundView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    final class BackgroundView: NSView {
        private var eventMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()

            guard window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: .leftMouseDown
            ) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        func stopMonitoring() {
            guard let eventMonitor else { return }
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }

        private func handle(_ event: NSEvent) {
            guard let window,
                  event.window === window,
                  bounds.contains(convert(event.locationInWindow, from: nil)),
                  let contentView = window.contentView
            else { return }

            let hitPoint = contentView.convert(event.locationInWindow, from: nil)
            guard !isShelfItemInteraction(contentView.hitTest(hitPoint)) else { return }

            ShelfSelectionModel.shared.clear()
        }

        private func isShelfItemInteraction(_ hitView: NSView?) -> Bool {
            var view = hitView
            while let currentView = view {
                if currentView is any ShelfItemInteractionSurface {
                    return true
                }
                view = currentView.superview
            }
            return false
        }
    }
}

private struct ShelfQuickLookHost<Content: View>: View {
    @State private var service = QuickLookService()
    @ViewBuilder let content: (QuickLookService) -> Content

    var body: some View {
        content(service)
            .quickLookPresenter(using: service)
    }
}
