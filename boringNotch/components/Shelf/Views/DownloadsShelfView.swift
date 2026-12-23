//
//  DownloadsShelfView.swift
//  boringNotch
//
//  The shelf's Downloads tab: running transfers with speed, time left and a
//  cancel button, and the files that just finished, ready to drag out,
//  reveal, move, compress or AirDrop.
//

import AppKit
import SwiftUI

struct DownloadsShelfView: View {
    @ObservedObject private var watcher = DownloadWatcher.shared

    var body: some View {
        if watcher.rows.isEmpty && watcher.recent.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 24, weight: .light))
                Text("Nothing downloading")
                    .font(.system(.subheadline, design: .rounded).weight(.medium))
            }
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(watcher.rows) { RunningRow(row: $0) }
                    ForEach(watcher.recent) { FinishedRow(download: $0) }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct RunningRow: View {
    let row: DownloadRow

    private var detail: String {
        [row.bytesPerSecond.map(TransferFormat.speed), row.secondsLeft.map(TransferFormat.remaining)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.kind.symbol)
                .font(.system(size: 16))
                .foregroundStyle(Color.effectiveAccent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let fraction = row.fraction {
                    ProgressView(value: fraction).progressViewStyle(.linear).tint(Color.effectiveAccent)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(Color.effectiveAccent)
                }
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
                }
            }
            if row.canCancel {
                Button { DownloadWatcher.shared.cancel(id: row.id) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help("Cancel")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
    }
}

private struct FinishedRow: View {
    let download: FinishedDownload
    @State private var status: String?
    @State private var quickLook = QuickLookService()

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: download.url.path))
                .resizable().frame(width: 28, height: 28)
                .onDrag { NSItemProvider(contentsOf: download.url) ?? NSItemProvider() }
                .help("Drag out")
            VStack(alignment: .leading, spacing: 1) {
                Text(download.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(status ?? download.date.formatted(.relative(presentation: .named)))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 4)
            if FeatureFlag.quickLook.isEnabled {
                action("eye", "Quick Look") { quickLook.show(urls: [download.url]) }
            }
            if FeatureFlag.pinning.isEnabled {
                action(PinStore.isPinned(PinStore.file(download.url).id) ? "pin.fill" : "pin", "Pin") {
                    PinStore.toggle(PinStore.file(download.url))
                    status = String(localized: "Pinned")
                }
            }
            action("arrow.up.forward.app", "Open") { NSWorkspace.shared.open(download.url) }
            action("magnifyingglass", "Reveal in Finder") { FileActions.reveal([download.url]) }
            action("folder", "Move to…") {
                Task {
                    if let moved = try? await FileActions.move([download.url]).first?.to {
                        DownloadWatcher.shared.replace(download, with: moved)
                        status = String(localized: "Moved")
                    }
                }
            }
            action("tray.and.arrow.down", "Put on shelf") {
                if let provider = NSItemProvider(contentsOf: download.url) { ShelfStateViewModel.shared.load([provider]) }
                status = String(localized: "On the shelf")
            }
            action("dot.radiowaves.left.and.right", "AirDrop") { FileActions.airDrop([download.url]) }
            action("doc.zipper", "Compress") {
                Task {
                    if let archive = try? await FileActions.compress([download.url]) {
                        FileActions.reveal([archive])
                        status = String(localized: "Compressed")
                    }
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
        .animation(.smooth(duration: 0.2), value: status)
        .quickLookPresenter(using: quickLook)
    }

    private func action(_ symbol: String, _ help: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.75))
        .help(help)
    }
}
