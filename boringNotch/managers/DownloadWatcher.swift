//
//  DownloadWatcher.swift
//  boringNotch
//
//  Shows browser downloads, Finder copies and AirDrop receives as a live
//  activity in the closed notch.
//
//  Two sources, merged:
//  • NSProgress file publishing — the same mechanism that draws the progress
//    bar on a file's icon in Finder. Safari, Finder copies and AirDrop (and
//    recent Chromium builds) publish through it, with the operation kind.
//  • A light poll of ~/Downloads for in-flight files (.download bundles,
//    .crdownload, .part) for browsers that do not publish progress.
//

import AppKit
import Combine
import Defaults
import Foundation

enum DownloadKind: Equatable {
    case browser, copy, airdrop

    var symbol: String {
        switch self {
        case .browser: "arrow.down.circle.fill"
        case .copy: "doc.on.doc.fill"
        case .airdrop: "dot.radiowaves.left.and.right"
        }
    }
}

struct DownloadActivity: Equatable {
    var name: String
    /// nil = size unknown.
    var fraction: Double?
    var count: Int
    var kind: DownloadKind
    var finished: Bool
}

@MainActor
final class DownloadWatcher: ObservableObject {
    static let shared = DownloadWatcher()

    @Published private(set) var activity: DownloadActivity?

    private struct Item {
        var name: String
        var fraction: Double?
        var kind: DownloadKind
        var polled: Bool
    }

    private var items: [String: Item] = [:]
    private var subscription: Any?
    private var pollTimer: Timer?
    private var finishTask: Task<Void, Never>?
    private var lastFinishedName = ""
    private var observers: [String: [NSKeyValueObservation]] = [:]
    private var started = false
    private var defaultsTask: Task<Void, Never>?

    func start() {
        guard !started else { return }
        started = true
        defaultsTask = Task { [weak self] in
            for await _ in Defaults.updates(.downloadActivity) {
                self?.configure()
            }
        }
    }

    private func configure() {
        if Defaults[.downloadActivity] {
            subscribe()
            if pollTimer == nil {
                pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.poll() }
                }
                pollTimer?.tolerance = 0.3
            }
        } else {
            if let subscription { Progress.removeSubscriber(subscription) }
            subscription = nil
            pollTimer?.invalidate()
            pollTimer = nil
            items.removeAll()
            observers.removeAll()
            publish()
        }
    }

    // MARK: Demo

    private var demoTask: Task<Void, Never>?

    /// A fake download for the Settings "Preview" button and the tour.
    func runDemo() {
        demoTask?.cancel()
        demoTask = Task { [weak self] in
            for i in 0...24 {
                guard !Task.isCancelled, let self else { return }
                self.activity = DownloadActivity(name: "Holiday-photos.zip", fraction: Double(i) / 24, count: 1, kind: .browser, finished: false)
                try? await Task.sleep(for: .milliseconds(220))
            }
            self?.activity = DownloadActivity(name: "Holiday-photos.zip", fraction: 1, count: 1, kind: .browser, finished: true)
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.demoTask = nil
            if self?.items.isEmpty == true { self?.activity = nil }
        }
    }

    // MARK: NSProgress

    private func subscribe() {
        guard subscription == nil else { return }
        subscription = Progress.addSubscriber(forFileURL: URL(fileURLWithPath: "/")) { [weak self] progress in
            let box = ProgressBox(progress)
            Task { @MainActor in self?.attach(box.progress) }
            return { [weak self] in
                Task { @MainActor in self?.detach(id: box.id) }
            }
        }
    }

    private final class ProgressBox: @unchecked Sendable {
        let progress: Progress
        let id: String
        init(_ progress: Progress) {
            self.progress = progress
            self.id = "p-\(ObjectIdentifier(progress).hashValue)"
        }
    }

    private func kind(of progress: Progress) -> DownloadKind? {
        let op = progress.fileOperationKind
        if op == .receiving { return Defaults[.downloadWatchAirDrop] ? .airdrop : nil }
        if op == .copying || op == .duplicating { return Defaults[.downloadWatchFinder] ? .copy : nil }
        if op == .downloading || op == .decompressingAfterDownloading { return Defaults[.downloadWatchBrowsers] ? .browser : nil }
        if op == .uploading { return nil }
        // No kind published: a file progress from a download-ish app.
        return Defaults[.downloadWatchBrowsers] ? .browser : nil
    }

    private func attach(_ progress: Progress) {
        guard Defaults[.downloadActivity], progress.kind == .file, let kind = kind(of: progress) else { return }
        let id = "p-\(ObjectIdentifier(progress).hashValue)"
        let name = progress.userInfo[.fileURLKey].flatMap { ($0 as? URL)?.lastPathComponent }
            ?? progress.localizedDescription
            ?? "File"
        items[id] = Item(name: cleaned(name), fraction: fraction(progress), kind: kind, polled: false)
        let obs = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] p, _ in
            let value = p.isIndeterminate ? nil : p.fractionCompleted
            Task { @MainActor in
                self?.items[id]?.fraction = value
                self?.publish()
            }
        }
        observers[id] = [obs]
        publish()
    }

    private func detach(id: String) {
        observers[id] = nil
        guard let item = items.removeValue(forKey: id) else { return }
        finish(named: item.name, kind: item.kind)
        publish()
    }

    private func fraction(_ p: Progress) -> Double? {
        p.isIndeterminate || p.totalUnitCount <= 0 ? nil : p.fractionCompleted
    }

    // MARK: ~/Downloads polling

    private static let realHome: URL = {
        if let dir = getpwuid(getuid())?.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir))
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    private func poll() {
        guard Defaults[.downloadActivity], Defaults[.downloadWatchBrowsers] else {
            clearPolled()
            return
        }
        let dir = Self.realHome.appendingPathComponent("Downloads", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
        var seen = Set<String>()
        for url in entries {
            let ext = url.pathExtension.lowercased()
            guard ["download", "crdownload", "part", "opdownload"].contains(ext) else { continue }
            let id = "f-" + url.lastPathComponent
            seen.insert(id)
            var fraction: Double?
            if ext == "download" {
                // Safari keeps its byte counts in the bundle's Info.plist.
                let plist = url.appendingPathComponent("Info.plist")
                if let data = try? Data(contentsOf: plist),
                   let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   let total = (dict["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.doubleValue, total > 0,
                   let got = (dict["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.doubleValue {
                    fraction = min(got / total, 1)
                }
            }
            // A published NSProgress for the same file is more precise.
            let base = url.deletingPathExtension().lastPathComponent
            if items.values.contains(where: { !$0.polled && ($0.name == base || $0.name == url.lastPathComponent) }) { continue }
            items[id] = Item(name: cleaned(url.lastPathComponent), fraction: fraction, kind: .browser, polled: true)
        }
        for key in items.keys where key.hasPrefix("f-") && !seen.contains(key) {
            if let item = items.removeValue(forKey: key) { finish(named: item.name, kind: item.kind) }
        }
        publish()
    }

    private func clearPolled() {
        let before = items.count
        items = items.filter { !$0.value.polled }
        if items.count != before { publish() }
    }

    // MARK: Publishing

    private func cleaned(_ name: String) -> String {
        var n = name
        for ext in [".download", ".crdownload", ".part", ".opdownload"] where n.lowercased().hasSuffix(ext) {
            n = String(n.dropLast(ext.count))
        }
        return n
    }

    private func finish(named name: String, kind: DownloadKind) {
        lastFinishedName = name
        guard items.isEmpty else { return }
        activity = DownloadActivity(name: name, fraction: 1, count: 1, kind: kind, finished: true)
        finishTask?.cancel()
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, let self else { return }
            if self.items.isEmpty { self.activity = nil }
        }
    }

    private func publish() {
        if demoTask != nil, items.isEmpty { return }
        guard !items.isEmpty else {
            // finish() owns the "completed" tail; otherwise nothing to show.
            if activity?.finished != true { activity = nil }
            return
        }
        finishTask?.cancel()
        // Lead with the most advanced item.
        let lead = items.values.max { ($0.fraction ?? -1) < ($1.fraction ?? -1) }!
        let q = lead.fraction.map { (($0 * 100).rounded()) / 100 }
        let next = DownloadActivity(name: lead.name, fraction: q, count: items.count, kind: lead.kind, finished: false)
        if next != activity { activity = next }
    }
}
