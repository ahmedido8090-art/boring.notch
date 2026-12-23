//
//  SearchPanelView.swift
//  boringNotch
//
//  The Search tab: one box over pins, the shelf, the clipboard, recent downloads
//  and cached lyrics, plus `>` commands. Return runs the first result.
//

import AppKit
import Defaults
import SwiftUI

@MainActor
final class SearchPanelModel: ObservableObject {
    @Published var text = "" { didSet { refresh() } }
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var commands: [SearchCommand] = []
    @Published var armedCommand: SearchCommand.ID?
    @Published var flash: String?
    /// A QR code being shown over the results.
    @Published var qrImage: NSImage?

    private var lyricTask: Task<Void, Never>?
    private var lyricHits: [SearchHit] = []

    var query: SearchQuery { SearchQuery.parse(text) }

    func refresh() {
        let query = query
        if query.isCommand {
            commands = (SearchCommand.sendCommand(for: query.text).map { [$0] } ?? []) + SearchCommand.matching(query.text)
            hits = []
            return
        }
        commands = []
        let wantsLyrics = query.source == nil || query.source == .lyrics
        lyricTask?.cancel()
        if wantsLyrics, query.text.count >= 3 {
            let text = query.text
            lyricTask = Task { [weak self] in
                let found = await Task.detached { LyricsDiskCache.search(text) }.value
                guard !Task.isCancelled else { return }
                self?.lyricHits = found.enumerated().map { index, item in
                    SearchHit(id: "lyric:\(index):\(item.line)", source: .lyrics, title: item.line, detail: String(localized: "Lyrics cache"),
                              symbol: SearchSource.lyrics.symbol, action: .copy(item.line))
                }
                self?.rebuild()
            }
        } else {
            lyricHits = []
        }
        rebuild()
    }

    private func rebuild() {
        let query = query
        guard !query.isCommand else { return }
        hits = UniversalSearch.results(for: query, in: gather())
    }

    /// Everything searchable right now, as plain hits.
    private func gather() -> [SearchHit] {
        let pins = Defaults[.pinnedItems]
        var all: [SearchHit] = []

        for pin in pins {
            let action: SearchHit.Action
            switch pin.kind {
            case .file: action = pin.resolvedFileURL.map { .open($0) } ?? .copy(pin.payload)
            case .link: action = URL(string: pin.payload).map { .open($0) } ?? .copy(pin.payload)
            case .text: action = .copy(pin.payload)
            case .track: action = .copyTrack(pin.payload)
            }
            all.append(SearchHit(id: "pin:" + pin.id, source: .pins, title: pin.title, detail: pin.group ?? pin.detail, symbol: pin.symbol,
                                 pinned: true, pinID: pin.id, action: action, keywords: [pin.payload, pin.group ?? ""]))
        }

        for item in ShelfStateViewModel.shared.items {
            let name = item.displayName
            guard !name.isEmpty else { continue }
            let pin: PinnedItem?
            let action: SearchHit.Action
            switch item.kind {
            case .file:
                if let url = item.fileURL { pin = PinStore.file(url); action = .reveal(url) } else { continue }
            case .link(let url): pin = PinStore.link(url); action = .open(url)
            case .text(let string): pin = PinStore.text(string); action = .copy(string)
            }
            all.append(SearchHit(id: "shelf:\(item.id)", source: .shelf, title: name, detail: nil, symbol: pin?.symbol ?? "tray",
                                 pinned: false, pinID: pin?.id, action: action))
        }

        for entry in ClipboardHistory.shared.entries {
            guard !entry.title.isEmpty else { continue }
            let pin = entry.text.map { PinStore.text($0) }
            all.append(SearchHit(id: "clip:\(entry.id)", source: .clipboard, title: String(entry.title.prefix(120)), detail: entry.sourceApp,
                                 symbol: entry.isImage ? "photo" : "doc.on.clipboard", pinID: pin?.id, action: .pasteClip(entry.id),
                                 keywords: [entry.ocrText ?? ""]))
        }

        for download in DownloadWatcher.shared.recent {
            all.append(SearchHit(id: "dl:\(download.id)", source: .downloads, title: download.name,
                                 detail: download.url.deletingLastPathComponent().lastPathComponent, symbol: "arrow.down.circle",
                                 pinID: PinStore.file(download.url).id, action: .reveal(download.url)))
        }

        // A hit that is already pinned shows once, in the Pinned group.
        let pinnedIDs = Set(pins.map(\.id))
        all.removeAll { $0.source != .pins && $0.pinID.map(pinnedIDs.contains) == true }
        return all + lyricHits
    }

    // MARK: Actions

    func run(_ hit: SearchHit, vm: BoringViewModel) {
        switch hit.action {
        case .copy(let string), .copyTrack(let string):
            FileActions.copy(string)
            flash = String(localized: "Copied")
        case .open(let url):
            NSWorkspace.shared.open(url)
        case .reveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .showShelf:
            BoringViewCoordinator.shared.currentView = .shelf
        case .pasteClip(let id):
            if let entry = ClipboardHistory.shared.entries.first(where: { $0.id == id }) {
                ClipboardHistory.shared.copy(entry)
                flash = String(localized: "Copied")
            }
        }
    }

    func togglePin(_ hit: SearchHit) {
        if hit.source == .pins, let id = hit.pinID {
            Defaults[.pinnedItems] = Defaults[.pinnedItems].filter { $0.id != id }
        } else if let id = hit.pinID, let item = pinItem(for: hit, id: id) {
            PinStore.toggle(item)
        }
        rebuild()
    }

    private func pinItem(for hit: SearchHit, id: String) -> PinnedItem? {
        switch hit.action {
        case .reveal(let url), .open(let url) where url.isFileURL: PinStore.file(url)
        case .open(let url): PinStore.link(url)
        case .copy(let string), .copyTrack(let string): PinStore.text(string)
        case .pasteClip(let clipID): ClipboardHistory.shared.entries.first { $0.id == clipID }?.text.map { PinStore.text($0) }
        case .showShelf: nil
        }
    }

    func run(_ command: SearchCommand) {
        if command.destructive, armedCommand != command.id {
            armedCommand = command.id
            return
        }
        armedCommand = nil
        switch command.kind {
        case .openSettings: SettingsWindowController.shared.showWindow()
        case .openHome: BoringViewCoordinator.shared.currentView = .home
        case .openShelf: BoringViewCoordinator.shared.currentView = .shelf
        case .openTasks: BoringViewCoordinator.shared.currentView = .tasks
        case .openSearch: BoringViewCoordinator.shared.currentView = .search
        case .pinCurrentTrack: pinCurrentTrack()
        case .exportSettings: SettingsTools.exportToFile()
        case .qrFromClipboard: showQR()
        case .scanClipboardQR: scanQR()
        case .sendClipboardToPhone: send(NSPasteboard.general.string(forType: .string) ?? "")
        case .sendToPhone(let text): send(text)
        case .clearClipboard:
            ClipboardHistory.shared.clear()
            flash = String(localized: "Clipboard cleared")
        }
        text = ""
    }

    private func showQR() {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            flash = String(localized: "Copy some text or a link first")
            return
        }
        if let image = QRTools.generate(text) { qrImage = image } else { flash = String(localized: "That's too long for a QR code") }
    }

    private func scanQR() {
        guard let image = NSImage(pasteboard: NSPasteboard.general) else {
            flash = String(localized: "Copy an image first (⌃⌘⇧4 takes a screenshot to the clipboard)")
            return
        }
        let codes = QRTools.decode(image)
        if let first = codes.first {
            FileActions.copy(first)
            flash = codes.count == 1 ? String(localized: "Copied: \(String(first.prefix(40)))") : QRTools.summary(of: codes)
        } else {
            flash = QRTools.summary(of: codes)
        }
    }

    private func send(_ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipient = Defaults[.selfMessageRecipient]
        guard !body.isEmpty else { flash = String(localized: "Nothing to send"); return }
        guard HelperScripts.isValidRecipient(recipient) else {
            flash = String(localized: "Set your number or Apple ID email in Settings → Extras")
            return
        }
        flash = String(localized: "Sending…")
        Task {
            let result = await XPCHelperClient.shared.sendMessage(body, to: recipient)
            flash = result.sent ? String(localized: "Sent to your iPhone") : String(localized: "Couldn't send: allow the helper to control Messages")
        }
    }

    func pinCurrentTrack() {
        let music = MusicManager.shared
        guard !music.songTitle.isEmpty else { return }
        PinStore.toggle(PinStore.track(title: music.songTitle, artist: music.artistName))
        flash = String(localized: "Pinned the current track")
        rebuild()
    }
}

struct SearchPanelView: View {
    @EnvironmentObject var vm: BoringViewModel
    @StateObject private var model = SearchPanelModel()
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @FocusState private var fieldFocused: Bool
    @State private var editing = false
    @State private var window: NSWindow?
    @State private var quickLook = QuickLookService()

    var body: some View {
        VStack(spacing: 6) {
            searchField
            ZStack {
                results.privacyShielded()
                if let qr = model.qrImage { qrCard(qr) }
            }
        }
        .quickLookPresenter(using: quickLook)
        .padding(.horizontal, 8)
        .background(BannerWindowReader { window = $0 })
        .onAppear { model.refresh() }
        .onDisappear { endEditing() }
        .onChange(of: fieldFocused) { _, focused in if !focused { endEditing() } }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: model.query.isCommand ? "chevron.right.2" : "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
            ZStack(alignment: .leading) {
                TextField("Search everything — try @clip, #, or >", text: $model.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($fieldFocused)
                    .allowsHitTesting(editing)
                    .onSubmit(runFirst)
                    .onKeyPress(.escape) {
                        if model.text.isEmpty { fieldFocused = false } else { model.text = "" }
                        return .handled
                    }
                if !editing {
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: beginEditing)
                }
            }
            if let flash = model.flash {
                Text(flash).font(.caption2).foregroundStyle(Color.effectiveAccent)
                    .task(id: flash) {
                        try? await Task.sleep(for: .seconds(1.5))
                        model.flash = nil
                    }
            }
            if !model.text.isEmpty {
                Button { model.text = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(.white.opacity(editing ? 0.2 : 0.12)))
        .overlay(Capsule().stroke(editing ? Color.effectiveAccent : .clear, lineWidth: 1.5))
        .padding(.top, 4)
    }

    @ViewBuilder
    private var results: some View {
        if model.query.isCommand {
            list {
                ForEach(model.commands) { command in
                    row(symbol: command.symbol, title: model.armedCommand == command.id ? String(localized: "Press again to confirm: \(command.title)") : command.title,
                        detail: nil, trailing: nil) { model.run(command) }
                }
            }
        } else if model.hits.isEmpty {
            VStack(spacing: 4) {
                Image(systemName: "magnifyingglass").font(.system(size: 20)).foregroundStyle(.white.opacity(0.4))
                Text(model.query.isEmpty ? "Pin things to find them here" : "Nothing found").font(.caption).foregroundStyle(.white.opacity(0.5))
                if model.query.isEmpty {
                    Button("Pin the current track") { model.pinCurrentTrack() }.font(.caption).buttonStyle(.borderless)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            list {
                ForEach(model.hits) { hit in
                    row(symbol: hit.symbol, title: hit.title, detail: hit.source.title + (hit.detail.map { " · \($0)" } ?? ""),
                        trailing: hit.pinID == nil || !FeatureFlag.pinning.isEnabled ? nil : (hit.pinned ? "pin.fill" : "pin"),
                        pinAction: { model.togglePin(hit) }, previewURL: previewURL(for: hit)) {
                        model.run(hit, vm: vm)
                    }
                }
            }
        }
    }

    private func qrCard(_ image: NSImage) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: image).resizable().interpolation(.none).frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 6) {
                Text("Scan with your phone").font(.system(size: 12, weight: .semibold))
                Button("Copy image") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    model.flash = String(localized: "Copied")
                }
                Button("Save…") { saveQR(image) }
                Button("Close") { model.qrImage = nil }
            }
            .buttonStyle(.borderless).font(.caption)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15)))
    }

    private func saveQR(_ image: NSImage) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "QR Code.png"
        panel.allowedContentTypes = [.png]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, let data = QRTools.pngData(image) else { return }
        try? data.write(to: url)
    }

    private func list<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView { LazyVStack(spacing: 2) { content() } }
            .scrollIndicators(.hidden)
            .onHover { vm.isHoveringScrollable = $0 }
    }

    /// Files can be previewed in place with Quick Look.
    private func previewURL(for hit: SearchHit) -> URL? {
        guard FeatureFlag.quickLook.isEnabled else { return nil }
        switch hit.action {
        case .open(let url), .reveal(let url): return url.isFileURL && FileManager.default.fileExists(atPath: url.path) ? url : nil
        default: return nil
        }
    }

    private func row(symbol: String, title: String, detail: String?, trailing: String?, pinAction: (() -> Void)? = nil,
                     previewURL: URL? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(Color.effectiveAccent)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 12)).lineLimit(1).foregroundStyle(.white)
                if let detail { Text(detail).font(.system(size: 10)).lineLimit(1).foregroundStyle(.white.opacity(NotchAccessibility.secondaryOpacity(0.55))) }
            }
            Spacer(minLength: 4)
            if let previewURL {
                Button { quickLook.show(urls: [previewURL]) } label: { Image(systemName: "eye").font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                    .help("Quick Look")
            }
            if let trailing, let pinAction {
                Button(action: pinAction) { Image(systemName: trailing).font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                    .help("Pin or unpin")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.06)))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }

    private func runFirst() {
        if model.query.isCommand, let command = model.commands.first { model.run(command) }
        else if let hit = model.hits.first { model.run(hit, vm: vm) }
    }

    private func beginEditing() {
        guard !editing else { return }
        editing = true
        vm.isPopoverActive = true
        (window as? BoringNotchSkyLightWindow)?.wantsKeyForTextInput = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true }
    }

    private func endEditing() {
        guard editing else { return }
        editing = false
        (window as? BoringNotchSkyLightWindow)?.wantsKeyForTextInput = false
        vm.isPopoverActive = false
    }
}
