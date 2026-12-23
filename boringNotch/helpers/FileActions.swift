//
//  FileActions.swift
//  boringNotch
//
//  The things you do with a file once you have it: reveal, move, compress,
//  AirDrop, copy as a Markdown link. Shared by the Downloads tab and the
//  shelf's drop zone so both behave the same.
//

import AppKit
import Foundation

enum FileActionError: Error { case cancelled, failed(String) }

/// What a Move actually did to one file, so Undo can reverse it faithfully: a real move goes
/// back where it came from, but a fall-back copy means the original never left, so undoing it
/// removes the copy.
struct MoveRecord: Equatable {
    var from: URL
    var to: URL
    var copied: Bool
}

@MainActor
enum FileActions {
    // MARK: Pure helpers

    /// `[name](file:///path)` — what chat apps and note tools expect.
    nonisolated static func markdownLink(for url: URL) -> String {
        let label = url.lastPathComponent
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        return "[\(label)](\(url.absoluteString))"
    }

    /// A destination path that doesn't clobber anything: `a.zip`, `a 2.zip`, `a 3.zip`…
    nonisolated static func uniqueDestination(for name: String, in folder: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while exists(candidate) {
            let numbered = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = folder.appendingPathComponent(numbered)
            n += 1
        }
        return candidate
    }

    // MARK: Actions

    static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func copy(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    static func copyMarkdownLinks(_ urls: [URL]) {
        copy(urls.map(markdownLink(for:)).joined(separator: "\n"))
    }

    /// Hands the files to AirDrop's own picker.
    @discardableResult
    static func airDrop(_ urls: [URL]) -> Bool {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return false }
        service.perform(withItems: urls)
        return true
    }

    /// Asks for a folder, then moves the files there. Returns the new locations.
    static func move(_ urls: [URL], startingIn start: URL? = nil) async throws -> [MoveRecord] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Move Here")
        panel.message = String(localized: "Choose where to move the file")
        panel.directoryURL = start
        // The notch panel is non-activating; bring the app forward so the sheet can take focus.
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folder = panel.url else { throw FileActionError.cancelled }
        let didAccess = folder.startAccessingSecurityScopedResource()
        defer { if didAccess { folder.stopAccessingSecurityScopedResource() } }
        var moved: [MoveRecord] = []
        for url in urls {
            let destination = uniqueDestination(for: url.lastPathComponent, in: folder)
            do {
                try FileManager.default.moveItem(at: url, to: destination)
                moved.append(MoveRecord(from: url, to: destination, copied: false))
            } catch {
                // Source folders the sandbox can't write to: fall back to a copy.
                do {
                    try FileManager.default.copyItem(at: url, to: destination)
                    moved.append(MoveRecord(from: url, to: destination, copied: true))
                } catch {
                    throw FileActionError.failed(error.localizedDescription)
                }
            }
        }
        return moved
    }

    /// Reverses a move: files go back, copies are trashed. Returns false if anything couldn't be undone.
    @discardableResult
    static func undo(_ records: [MoveRecord]) -> Bool {
        var ok = true
        for record in records {
            do {
                if record.copied {
                    try FileManager.default.trashItem(at: record.to, resultingItemURL: nil)
                } else {
                    try FileManager.default.moveItem(at: record.to, to: uniqueDestination(for: record.from.lastPathComponent, in: record.from.deletingLastPathComponent()))
                }
            } catch { ok = false }
        }
        return ok
    }

    /// Moves files made by this app to the Trash (Undo for Compress and Convert).
    @discardableResult
    static func trash(_ urls: [URL]) -> Bool {
        var ok = true
        for url in urls {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { ok = false }
        }
        return ok
    }

    /// Zips the files into a temporary folder (never next to the originals).
    /// Returns the archive, ready to reveal, drag or share.
    static func compress(_ urls: [URL]) async throws -> URL {
        guard let first = urls.first else { throw FileActionError.failed("Nothing to compress") }
        return try await Task.detached(priority: .userInitiated) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BoringNotchArchives", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let archiveName = urls.count == 1 ? first.deletingPathExtension().lastPathComponent + ".zip" : "Archive.zip"
            let destination = uniqueDestination(for: archiveName, in: folder)

            // NSFileCoordinator's `.forUploading` hands back a zip of whatever it
            // reads — a file, a folder or a package — without needing a subprocess.
            // Several items are staged in one folder first so they share an archive.
            var staging: URL?
            var source = first
            if urls.count > 1 {
                let stage = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                for url in urls {
                    try FileManager.default.copyItem(at: url, to: uniqueDestination(for: url.lastPathComponent, in: stage))
                }
                staging = stage
                source = stage
            }
            defer { if let staging { try? FileManager.default.removeItem(at: staging) } }

            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: .forUploading, error: &coordinationError) { zipped in
                do { try FileManager.default.copyItem(at: zipped, to: destination) } catch { copyError = error }
            }
            if let error = coordinationError ?? copyError.map({ $0 as NSError }) {
                throw FileActionError.failed(error.localizedDescription)
            }
            return destination
        }.value
    }

    /// File URLs behind a set of dropped item providers.
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var result: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier("public.file-url") {
            let url: URL? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                    if let data = item as? Data {
                        continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                    } else {
                        continuation.resume(returning: item as? URL)
                    }
                }
            }
            if let url { result.append(url) }
        }
        return result
    }
}
