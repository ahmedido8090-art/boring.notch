//
//  PCControlCard.swift
//  boringNotch
//
//  Everything for the PC in one card that grows over the Tools tab (like the file card on the shelf): the screen, files,
//  power, picture quality and the sharing switches. Dropping files on it sends them.
//

import AppKit
import Defaults
import SwiftUI

struct PCControlCard: View {
    let onClose: () -> Void
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var status = PCLinkClient.shared.status
    @Default(.pcLinkQuality) private var quality
    @Default(.pcLinkPaused) private var paused
    @Default(.pcLinkShareClipboard) private var clipboard
    @Default(.pcLinkSound) private var sound
    @State private var armed: PCPower.Action?
    @State private var armTask: Task<Void, Never>?
    @State private var dropTargeted = false

    private var connected: Bool { status.state == .connected }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                header
                Picker("Quality", selection: $quality) {
                    ForEach(PCQuality.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.mini)
                .frame(width: 236)
                HStack(spacing: 10) {
                    switchChip("Clipboard", symbol: "doc.on.clipboard", isOn: $clipboard)
                    switchChip("Sound", symbol: "speaker.wave.2", isOn: $sound)
                    switchChip("Pause", symbol: "pause.circle", isOn: $paused)
                    Spacer(minLength: 0)
                }
                transferLine
            }
            .frame(width: 236, alignment: .leading)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                chip("Screen", "display", enabled: connected && !paused) { PCScreenViewer.shared.open() }
                chip("Send files", "paperplane", enabled: connected && !paused) { PCFileTransfer.chooseAndSend() }
                chip("Lock", "lock", enabled: connected && !paused) { PCPower.sendToPC(.lock) }
                chip("Settings", "gearshape", enabled: true) { SettingsWindowController.shared.show(tab: .pc) }
                power("Sleep", "moon.zzz", .sleep)
                power("Restart", "arrow.clockwise", .restart)
                power("Shut down", "power", .shutdown)
                chip("Close", "xmark", enabled: true, action: onClose)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(dropTargeted ? Color.effectiveAccent : .white.opacity(0.15), lineWidth: dropTargeted ? 2 : 1))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            vm.dropInteraction.dropEvent = true  // so the notch doesn't treat this drop as a stray one and close
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { PCFileTransfer.shared.send(urls: [url]) } }
            }
            return connected && !paused
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(dotColor).frame(width: 8, height: 8)
            Text(status.pcName.isEmpty ? "My PC" : status.pcName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(statusText).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
        }
    }

    private var transferLine: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let text = status.transferText {
                Text(text).font(.system(size: 10)).lineLimit(1)
                if let fraction = status.transferFraction { ProgressView(value: fraction).controlSize(.small) }
                if status.transferFraction == nil, let url = status.lastReceived, text.hasPrefix("Received") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.link).font(.system(size: 10))
                }
            } else {
                Text("Drop files here to send them").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private var dotColor: Color {
        switch status.state {
        case .connected: return .green
        case .connecting: return .yellow
        case .paused: return .orange
        default: return .gray
        }
    }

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

    private func chip(_ title: LocalizedStringKey, _ symbol: String, enabled: Bool, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.11)))
            .foregroundStyle(tint)
            .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// Sleep, restart and shut down ask twice: the first tap arms the button, the second one goes.
    private func power(_ title: String, _ symbol: String, _ action: PCPower.Action) -> some View {
        let isArmed = armed == action
        return chip(isArmed ? "Sure?" : LocalizedStringKey(title), isArmed ? "exclamationmark.triangle.fill" : symbol,
                    enabled: connected && !paused, tint: isArmed ? .red : .white) {
            if isArmed {
                armed = nil
                PCPower.sendToPC(action)
            } else {
                armed = action
                armTask?.cancel()
                armTask = Task {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { armed = nil }
                }
            }
        }
    }

    private func switchChip(_ title: LocalizedStringKey, symbol: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(title).font(.system(size: 8, weight: .semibold))
            }
            .frame(width: 70, height: 32)
            .background(RoundedRectangle(cornerRadius: 7).fill(isOn.wrappedValue ? Color.effectiveAccent.opacity(0.35) : .white.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }
}
