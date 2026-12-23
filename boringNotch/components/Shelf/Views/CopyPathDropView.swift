//
//  CopyPathDropView.swift
//  boringNotch
//
//  A drop zone in the shelf tab. Drop files or folders on it and their full
//  paths land on the clipboard (one per line); a row of follow-up actions then
//  appears for the same files: the zone grows over the shelf panel and lists
//  each action with its label (copy path, Markdown link, AirDrop, compress,
//  move, reveal), then shrinks back when you press Done or leave it alone.
//

import AppKit
import SwiftUI

struct CopyPathDropView: View {
    let dropInteraction: DropInteractionState
    @State private var dropped: [URL] = []
    @State private var status: String?
    /// Reverses the last Move, Compress or Convert; shown as a chip until it's used or the zone resets.
    @State private var undo: (() -> Bool)?
    @State private var resetTask: Task<Void, Never>?

    private var hasDrop: Bool { !dropped.isEmpty }

    var body: some View {
        @Bindable var interaction = dropInteraction
        let targeted = dropInteraction.copyPathTargeting

        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            hasDrop ? Color.green.opacity(0.9)
                                : targeted ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10])
                        )
                )
                .shadow(color: Color.black.opacity(0.6), radius: 6, x: 0, y: 2)

            if hasDrop { actions } else { prompt(targeted: targeted) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .animation(.spring(response: 0.36, dampingFraction: 0.7), value: targeted)
        .animation(.smooth(duration: 0.2), value: hasDrop)
        .onChange(of: hasDrop) { _, expanded in dropInteraction.copyPathExpanded = expanded }
        .onDisappear { dropInteraction.copyPathExpanded = false }
        .onDrop(of: [.fileURL], isTargeted: $interaction.copyPathTargeting) { providers in
            interaction.dropEvent = true
            Task { await receive(providers) }
            return true
        }
        .accessibilityLabel("Copy file path")
    }

    private func prompt(targeted: Bool) -> some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().fill(Color.white.opacity(targeted ? 0.11 : 0.09)).frame(width: 46, height: 46)
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(targeted ? Color.accentColor : Color.gray)
                    .scaleEffect(targeted ? 1.08 : 1)
            }
            Text("Copy path")
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .foregroundColor(.white.opacity(0.8))
        }
        .padding(8)
    }

    /// The expanded layout: the dropped files on the left, every action as an icon *and* a label.
    private var actions: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(spacing: 5) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: dropped[0].path))
                    .resizable().frame(width: 40, height: 40)
                Text(dropped.count == 1 ? dropped[0].lastPathComponent : String(localized: "\(dropped.count) items"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if let undo {
                    Button {
                        let ok = undo()
                        self.undo = nil
                        flash(ok ? String(localized: "Undone") : String(localized: "Couldn't undo"))
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.orange.opacity(0.28)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.orange)
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Text(status ?? String(localized: "Path copied"))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                }
                Button(action: clear) {
                    Text("Done")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .padding(.top, 2)
            }
            .frame(width: 110)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                action("doc.on.clipboard", "Copy path") {
                    FileActions.copy(dropped.map(\.path).joined(separator: "\n"))
                    flash(String(localized: "Path copied"))
                }
                action("link", "Markdown link") {
                    FileActions.copyMarkdownLinks(dropped)
                    flash(String(localized: "Link copied"))
                }
                action("dot.radiowaves.left.and.right", "AirDrop") {
                    if FileActions.airDrop(dropped) { flash(String(localized: "AirDrop…")) }
                }
                action("doc.zipper", "Compress") {
                    Task {
                        if let archive = try? await FileActions.compress(dropped) {
                            FileActions.reveal([archive])
                            flash(String(localized: "Compressed"))
                            offerUndo { FileActions.trash([archive]) }
                        }
                    }
                }
                action("folder", "Move to…") {
                    Task {
                        if let moved = try? await FileActions.move(dropped) {
                            let originals = dropped
                            dropped = moved.map(\.to)
                            flash(moved.contains { $0.copied } ? String(localized: "Copied (original stays)") : String(localized: "Moved"))
                            offerUndo {
                                let ok = FileActions.undo(moved)
                                if ok { dropped = originals }
                                return ok
                            }
                        }
                    }
                }
                action("magnifyingglass", "Reveal") { FileActions.reveal(dropped) }
                if !FileConverter.options(for: dropped).isEmpty {
                    action("arrow.triangle.2.circlepath", "Convert…") { showConvertMenu() }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func action(_ symbol: String, _ title: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 16)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.9))
    }

    private func offerUndo(_ run: @escaping () -> Bool) {
        withAnimation(.smooth(duration: 0.2)) { undo = run }
        scheduleReset(after: 12)
    }

    private final class MenuItem: NSMenuItem {
        var handler: (() -> Void)?
        @objc func fire() { handler?() }
    }

    private func showConvertMenu() {
        let files = dropped
        let menu = NSMenu(title: String(localized: "Convert"))
        var lastGroup = ""
        for option in FileConverter.options(for: files) {
            let group = String(option.id.prefix { $0 != "-" })
            if !lastGroup.isEmpty, group != lastGroup { menu.addItem(.separator()) }
            lastGroup = group
            let item = MenuItem(title: option.title, action: #selector(MenuItem.fire), keyEquivalent: "")
            item.target = item
            item.handler = { convert(option, files) }
            menu.addItem(item)
        }
        resetTask?.cancel()   // keep the zone open while the menu is up
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        scheduleReset(after: 12)
    }

    private func convert(_ option: ConversionOption, _ files: [URL]) {
        status = String(localized: "Converting…")
        Task {
            do {
                let made = try await FileConverter.run(option, on: files)
                FileActions.reveal(made)
                flash(String(localized: "Saved to Downloads"))
                offerUndo { FileActions.trash(made) }
            } catch {
                flash(String(localized: "Couldn't convert"))
            }
        }
    }

    private func receive(_ providers: [NSItemProvider]) async {
        let urls = await FileActions.urls(from: providers)
        guard !urls.isEmpty else { return }
        FileActions.copy(urls.map(\.path).joined(separator: "\n"))
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        dropped = urls
        status = nil
        scheduleReset(after: 15)
    }

    private func flash(_ text: String) {
        status = text
        scheduleReset(after: 10)
    }

    private func scheduleReset(after seconds: Double) {
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            clear()
        }
    }

    private func clear() {
        resetTask?.cancel()
        dropped = []
        status = nil
        undo = nil
    }
}
