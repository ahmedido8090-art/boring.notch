//
//  CopyPathDropView.swift
//  boringNotch
//
//  A drop zone in the shelf tab: drop files or folders on it and their full
//  paths land on the clipboard (one per line).
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CopyPathDropView: View {
    let dropInteraction: DropInteractionState
    @State private var copied: Int?
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        @Bindable var interaction = dropInteraction
        let targeted = dropInteraction.copyPathTargeting

        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            copied != nil ? Color.green.opacity(0.9)
                                : targeted ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
                        )
                )
                .shadow(color: Color.black.opacity(0.6), radius: 6, x: 0, y: 2)

            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(Color.white.opacity(targeted ? 0.11 : 0.09)).frame(width: 46, height: 46)
                    Image(systemName: copied != nil ? "checkmark" : "doc.on.clipboard")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(copied != nil ? Color.green : (targeted ? Color.accentColor : Color.gray))
                        .scaleEffect(targeted ? 1.08 : 1)
                        .contentTransition(.symbolEffect(.replace))
                }
                Text(copied.map { $0 == 1 ? String(localized: "Path copied") : String(localized: "\($0) paths copied") } ?? String(localized: "Copy path"))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(8)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .animation(.spring(response: 0.36, dampingFraction: 0.7), value: targeted)
        .animation(.smooth(duration: 0.2), value: copied)
        .onDrop(of: [.fileURL], isTargeted: $interaction.copyPathTargeting) { providers in
            interaction.dropEvent = true
            Task { await copyPaths(providers) }
            return true
        }
        .accessibilityLabel("Copy file path")
    }

    private func copyPaths(_ providers: [NSItemProvider]) async {
        var paths: [String] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url: URL? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data {
                        continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                    } else if let url = item as? URL {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            if let url { paths.append(url.path) }
        }
        guard !paths.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        copied = paths.count
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            copied = nil
        }
    }
}
