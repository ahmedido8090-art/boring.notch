//
//  PCFileTransfer.swift
//  boringNotch
//
//  Files between this Mac and the PC. Sending reads the file in 64 KB pieces and waits for each to be handed to the
//  network before the next, so a big file can't crowd out the picture, the sound or the mouse. Receiving writes to a
//  ".part" file in Downloads, checks the hash at the end, and only then gives it its name.
//

import AppKit
import CryptoKit
import Defaults
import Foundation

/// Where files from the PC wait until you choose what to do with them: a folder inside the app, with each file on the
/// notch's shelf. Nothing goes to Downloads or anywhere else on its own.
enum PCInbox {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let url = base.appendingPathComponent("PC Files", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func contains(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/")
    }

    /// Deletes a received file and the folder it arrived in.
    static func discard(_ url: URL) {
        guard contains(url) else { return }
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.removeItem(at: folder == directory ? url : folder)
    }

    /// Half-finished downloads from a crash, and files nobody kept on the shelf for a week.
    @MainActor static func tidy() {
        let kept = Set(ShelfStateViewModel.shared.items.compactMap { $0.fileURL?.deletingLastPathComponent().standardizedFileURL.path })
        let week = Date().addingTimeInterval(-7 * 86_400)
        for entry in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if entry.lastPathComponent.hasSuffix(".part") { try? FileManager.default.removeItem(at: entry); continue }
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if !kept.contains(entry.standardizedFileURL.path), modified < week { try? FileManager.default.removeItem(at: entry) }
        }
    }
}

final class PCFileTransfer: @unchecked Sendable {
    static let shared = PCFileTransfer()
    private let queue = DispatchQueue(label: "boringNotch.pclink.files")
    private var nextID: UInt32 = UInt32.random(in: 1...1_000_000)
    private var cancelled = Set<UInt32>()

    private struct Incoming {
        var handle: FileHandle
        var part: URL
        var name: String
        var size: Int64
        var received: Int64 = 0
        var hasher = SHA256()
    }
    private var incoming: [UInt32: Incoming] = [:]
    private var activeSends = 0

    private var status: PCLinkStatus { PCLinkClient.shared.status }

    /// The link's state and the viewer's, read from the main thread (where they live) without blocking it.
    private var isConnected: Bool { DispatchQueue.main.sync { MainActor.assumeIsolated { PCLinkClient.shared.status.state == .connected } } }
    private var viewerOpen: Bool { DispatchQueue.main.sync { MainActor.assumeIsolated { PCScreenViewer.shared.isOpen } } }

    // MARK: Sending

    func send(urls: [URL]) {
        for url in urls where !url.hasDirectoryPath { send(url) }
    }

    func send(_ url: URL) {
        // The file is opened here, while any access the caller holds (a shelf item's bookmark) is still in force; an open handle stays readable.
        let opened: (handle: FileHandle, size: Int64)? = {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let size = (attributes[.size] as? NSNumber)?.int64Value,
                  size <= PCFile.maxSize, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            return (handle, size)
        }()
        queue.async { [self] in
            guard isConnected else { try? opened?.handle.close(); return note("Connect to the PC first") }
            guard !Defaults[.pcLinkPaused] else { try? opened?.handle.close(); return note("Sharing is paused") }
            guard let (handle, size) = opened else { return note("Couldn't read \(url.lastPathComponent)") }
            nextID &+= 1
            let id = nextID
            activeSends += 1
            let name = PCFile.safeName(url.lastPathComponent)
            PCLinkClient.shared.sendJSON(.fileOffer, ["id": PCLinkValue.number(Double(id)), "name": PCLinkValue.string(name), "size": PCLinkValue.number(Double(size))])
            progress("Sending \(name)", 0)
            pump(id: id, name: name, handle: handle, size: size, offset: 0, hasher: SHA256(), started: Date())
        }
    }

    private func pump(id: UInt32, name: String, handle: FileHandle, size: Int64, offset: Int64, hasher: SHA256, started: Date) {
        var hasher = hasher
        if cancelled.remove(id) != nil || !isConnected {
            try? handle.close()
            activeSends -= 1
            return finish(activeSends == 0 ? "Not sent: \(name)" : nil)
        }
        let data = (try? handle.read(upToCount: PCFile.chunkSize)) ?? Data()
        if data.isEmpty {
            try? handle.close()
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            PCLinkClient.shared.sendJSON(.fileDone, ["id": PCLinkValue.number(Double(id)), "sha256": PCLinkValue.string(digest)])
            activeSends -= 1
            return finish(activeSends == 0 ? "Sent \(name)" : nil)
        }
        hasher.update(data: data)
        let next = offset + Int64(data.count)
        // Slower while a screen is being watched: that traffic matters more than the file.
        let busy = viewerOpen
        let gap = busy ? 0.02 : 0.0
        PCLinkClient.shared.send(.fileChunk, PCFile.chunk(id: id, offset: UInt64(offset), bytes: data)) { [weak self] ok in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + gap) {
                guard ok else {
                    try? handle.close()
                    self.activeSends -= 1
                    return self.finish("Couldn't send \(name)")
                }
                if Int(next / Int64(PCFile.chunkSize)) % 16 == 0 { self.progress("Sending \(name)", Double(next) / Double(max(1, size))) }
                self.pump(id: id, name: name, handle: handle, size: size, offset: next, hasher: hasher, started: started)
            }
        }
    }

    // MARK: Receiving

    func handleOffer(_ payload: Data) {
        queue.async { [self] in
            guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], let idNumber = json["id"] as? Double,
                  let rawName = json["name"] as? String, let size = (json["size"] as? Double).map(Int64.init) else { return }
            let id = UInt32(truncatingIfNeeded: Int64(idNumber))
            func refuse(_ reason: String) {
                PCLinkClient.shared.sendJSON(.fileCancel, ["id": PCLinkValue.number(Double(id)), "reason": PCLinkValue.string(reason)])
            }
            guard Defaults[.pcLinkAllowFiles], !Defaults[.pcLinkPaused] else { return refuse("off") }
            guard size >= 0, size <= PCFile.maxSize, incoming.count < PCFile.maxOffersAtOnce, incoming[id] == nil else { return refuse("too big") }
            let part = PCInbox.directory.appendingPathComponent(".bn-\(UUID().uuidString).part")
            guard FileManager.default.createFile(atPath: part.path, contents: nil), let handle = try? FileHandle(forWritingTo: part) else { return refuse("can't write") }
            incoming[id] = Incoming(handle: handle, part: part, name: PCFile.safeName(rawName), size: size)
            progress("Receiving \(PCFile.safeName(rawName))", 0)
        }
    }

    func handleChunk(_ payload: Data) {
        queue.async { [self] in
            guard let chunk = PCFile.parseChunk(payload), var file = incoming[chunk.id] else { return }
            // In order, and never more than was offered.
            guard Int64(chunk.offset) == file.received, file.received + Int64(chunk.bytes.count) <= file.size else {
                abort(chunk.id, reason: "out of order")
                return
            }
            do { try file.handle.write(contentsOf: chunk.bytes) } catch { return abort(chunk.id, reason: "disk") }
            file.received += Int64(chunk.bytes.count)
            file.hasher.update(data: chunk.bytes)
            incoming[chunk.id] = file
            if Int(file.received / Int64(PCFile.chunkSize)) % 16 == 0 { progress("Receiving \(file.name)", Double(file.received) / Double(max(1, file.size))) }
        }
    }

    func handleDone(_ payload: Data) {
        queue.async { [self] in
            guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], let idNumber = json["id"] as? Double,
                  let hash = json["sha256"] as? String else { return }
            let id = UInt32(truncatingIfNeeded: Int64(idNumber))
            guard var file = incoming.removeValue(forKey: id) else { return }
            try? file.handle.close()
            let digest = file.hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard file.received == file.size, digest == hash.lowercased() else {
                try? FileManager.default.removeItem(at: file.part)
                return finish("\(file.name) arrived damaged, so it was discarded")
            }
            // Its own folder, so two files with the same name never collide and the name stays as the PC sent it.
            let folder = PCInbox.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let destination = folder.appendingPathComponent(file.name)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file.part, to: destination)
                DispatchQueue.main.async {
                    PCLinkClient.shared.status.lastReceived = destination
                    if let bookmark = try? Bookmark(url: destination) {
                        ShelfStateViewModel.shared.add([ShelfItem(kind: .file(bookmark: bookmark.data))])
                        Defaults[.shelfMode] = "files"
                    }
                }
                finish("\(file.name) is on your shelf")
            } catch {
                try? FileManager.default.removeItem(at: file.part)
                finish("Couldn't save \(file.name)")
            }
        }
    }

    func handleCancel(_ payload: Data) {
        queue.async { [self] in
            guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], let idNumber = json["id"] as? Double else { return }
            let id = UInt32(truncatingIfNeeded: Int64(idNumber))
            cancelled.insert(id)
            if let file = incoming.removeValue(forKey: id) {
                try? file.handle.close()
                try? FileManager.default.removeItem(at: file.part)
                finish("\(file.name) was cancelled")
            } else if json["reason"] as? String == "off" {
                finish("The PC isn't accepting files")
            }
        }
    }

    private func abort(_ id: UInt32, reason: String) {
        if let file = incoming.removeValue(forKey: id) {
            try? file.handle.close()
            try? FileManager.default.removeItem(at: file.part)
        }
        PCLinkClient.shared.sendJSON(.fileCancel, ["id": PCLinkValue.number(Double(id)), "reason": PCLinkValue.string(reason)])
        finish("A file transfer failed (\(reason))")
    }

    /// A dropped link leaves nothing half-written behind.
    func dropAll() {
        queue.async { [self] in
            for file in incoming.values {
                try? file.handle.close()
                try? FileManager.default.removeItem(at: file.part)
            }
            incoming = [:]
            if activeSends == 0 { finish(nil) }
        }
    }

    // MARK: Status

    private func note(_ text: String) { finish(text) }

    private func progress(_ text: String, _ fraction: Double) {
        DispatchQueue.main.async { [status] in
            status.transferText = text
            status.transferFraction = fraction
        }
    }

    private func finish(_ text: String?) {
        DispatchQueue.main.async { [status] in
            status.transferText = text
            status.transferFraction = nil
        }
        guard text != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [status] in
            if status.transferFraction == nil, status.transferText == text { status.transferText = nil }
        }
    }

    static func install() {
        let files = PCFileTransfer.shared
        PCLinkClient.shared.onMessage(.fileOffer) { files.handleOffer($0) }
        PCLinkClient.shared.onMessage(.fileChunk) { files.handleChunk($0) }
        PCLinkClient.shared.onMessage(.fileDone) { files.handleDone($0) }
        PCLinkClient.shared.onMessage(.fileCancel) { files.handleCancel($0) }
        PCLinkClient.shared.onDisconnect { files.dropAll() }
        DispatchQueue.main.async { PCInbox.tidy() }
    }

    /// The window that asks which files to send.
    @MainActor static func chooseAndSend() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose files to send to the PC")
        if panel.runModal() == .OK { shared.send(urls: panel.urls) }
    }
}
