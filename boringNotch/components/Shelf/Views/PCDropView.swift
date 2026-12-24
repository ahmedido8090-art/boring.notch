//
//  PCDropView.swift
//  boringNotch
//
//  A drop zone in the shelf tab: drop files on it and they go to the linked PC. Files coming the other way land on
//  the shelf itself (see PCInbox).
//

import Defaults
import SwiftUI

struct PCDropView: View {
    let dropInteraction: DropInteractionState
    @ObservedObject private var status = PCLinkClient.shared.status
    @State private var flash: String?

    private var connected: Bool { status.state == .connected }

    var body: some View {
        @Bindable var interaction = dropInteraction
        let targeted = dropInteraction.pcTargeting

        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(targeted ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10]))
                )
                .shadow(color: Color.black.opacity(0.6), radius: 6, x: 0, y: 2)
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(Color.white.opacity(targeted ? 0.11 : 0.09)).frame(width: 46, height: 46)
                    Image(systemName: "display")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(targeted ? Color.accentColor : (connected ? Color.gray : Color.gray.opacity(0.5)))
                        .scaleEffect(targeted ? 1.08 : 1)
                }
                Text(flash ?? (connected ? String(localized: "Send to PC") : String(localized: "PC offline")))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(.white.opacity(0.8))
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .padding(6)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .animation(.spring(response: 0.36, dampingFraction: 0.7), value: targeted)
        .onDrop(of: [.fileURL], isTargeted: $interaction.pcTargeting) { providers in
            interaction.dropEvent = true
            Task { await receive(providers) }
            return true
        }
        .accessibilityLabel("Send files to the PC")
    }

    private func receive(_ providers: [NSItemProvider]) async {
        let urls = await FileActions.urls(from: providers)
        guard !urls.isEmpty else { return }
        guard connected else { return say(String(localized: "Connect to the PC first")) }
        let files = urls.filter { !$0.hasDirectoryPath }
        guard !files.isEmpty else { return say(String(localized: "Folders aren't sent yet")) }
        PCFileTransfer.shared.send(urls: files)
        say(files.count == 1 ? String(localized: "Sending…") : String(localized: "Sending \(files.count) files…"))
    }

    private func say(_ text: String) {
        flash = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if flash == text { flash = nil }
        }
    }
}
