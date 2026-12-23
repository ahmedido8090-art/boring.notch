//
//  DownloadWatcher.swift
//  boringNotch
//
//  Shows browser downloads, Finder copies, AirDrop receives, uploads and
//  Time Machine backups as a live activity in the closed notch, and keeps the
//  details (speed, time left, a cancel handle, the finished file) for the
//  Downloads tab in the shelf.
//
//  Three sources, merged:
//  • NSProgress file publishing — the same mechanism that draws the progress
//    bar on a file's icon in Finder. Safari, Finder copies, AirDrop, iCloud
//    uploads and recent Chromium builds publish through it, with the kind.
//  • A light poll of ~/Downloads for in-flight files (.download bundles,
//    .crdownload, .part) for browsers that do not publish progress.
//  • `tmutil status`, read through the XPC helper, for Time Machine.
//
//  Xcode builds and third-party uploads (Dropbox…) publish no progress a
//  sandboxed app can read, so they are not covered.
//

import AppKit
import Combine
import Defaults
import Foundation

enum DownloadKind: Equatable {
    case browser, copy, airdrop, upload, backup

    var symbol: String {
        switch self {
        case .browser: "arrow.down.circle.fill"
        case .copy: "doc.on.doc.fill"
        case .airdrop: "dot.radiowaves.left.and.right"
        case .upload: "arrow.up.circle.fill"
        case .backup: "externaldrive.fill.badge.timemachine"
        }
    }
}

/// What the closed-notch pill needs.
struct DownloadActivity: Equatable {
    var name: String
    /// nil = size unknown.
    var fraction: Double?
    var count: Int
    var kind: DownloadKind
    var finished: Bool
}

/// One running transfer, for the Downloads tab.
struct DownloadRow: Identifiable, Equatable {
    let id: String
    var name: String
    var kind: DownloadKind
    var fraction: Double?
    var bytesPerSecond: Double?
    var secondsLeft: TimeInterval?
    var canCancel: Bool
}

/// A transfer that completed and left a file behind.
struct FinishedDownload: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var url: URL
    var kind: DownloadKind
    var date = Date()
}

@MainActor
final class DownloadWatcher: ObservableObject {
    static let shared = DownloadWatcher()
    private static let inFlightExtensions = ["download", "crdownload", "part", "opdownload"]
    private static let recentLimit = 8

    @Published private(set) var activity: DownloadActivity?
    @Published private(set) var rows: [DownloadRow] = []
    @Published private(set) var recent: [FinishedDownload] = []

    private struct Item {
        var name: String
        var fraction: Double?
        var kind: DownloadKind
        var polled: Bool
        /// Where the file will end up (nil when unknown).
        var url: URL?
        var speed = SpeedEstimator()
        /// Speed is in bytes/s when true, otherwise in fraction/s.
        var measuresBytes = false
        var bytesTotal: Double?
    }

    private var items: [String: Item] = [:]
    private var progresses: [String: Progress] = [:]
    private var subscription: Any?
    private var pollTimer: Timer?
    private var backupTimer: Timer?
    private var finishTask: Task<Void, Never>?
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
            if backupTimer == nil {
                backupTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
                    Task { @MainActor in await self?.pollTimeMachine() }
                }
                backupTimer?.tolerance = 2
            }
        } else {
            if let subscription { Progress.removeSubscriber(subscription) }
            subscription = nil
            pollTimer?.invalidate()
            pollTimer = nil
            backupTimer?.invalidate()
            backupTimer = nil
            items.removeAll()
            progresses.removeAll()
            observers.removeAll()
            publish()
        }
    }

    // MARK: Actions

    /// Stops a transfer that can be stopped (NSProgress publishers that allow it).
    func cancel(id: String) {
        progresses[id]?.cancel()
    }

    /// Moves a download into its type folder; returns the new location, or nil if it stays put.
    private func sort(_ url: URL) -> URL? {
        let downloads = Self.downloadsFolder
        guard DownloadSorter.shouldSort(url, downloads: downloads) else { return nil }
        let folder = DownloadSorter.destinationFolder(for: url, downloads: downloads)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = FileActions.uniqueDestination(for: url.lastPathComponent, in: folder)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    func forget(_ download: FinishedDownload) {
        recent.removeAll { $0.id == download.id }
    }

    func replace(_ download: FinishedDownload, with url: URL) {
        guard let index = recent.firstIndex(of: download) else { return }
        recent[index].url = url
        recent[index].name = url.lastPathComponent
    }

    // MARK: Demo

    private var demoTask: Task<Void, Never>?

    /// A fake download for the Settings "Preview" button and the tour.
    func runDemo() {
        demoTask?.cancel()
        let name = "Holiday-photos.zip"
        demoTask = Task { [weak self] in
            for i in 0...24 {
                guard !Task.isCancelled, let self else { return }
                let fraction = Double(i) / 24
                self.activity = DownloadActivity(name: name, fraction: fraction, count: 1, kind: .browser, finished: false)
                self.rows = [DownloadRow(id: "demo", name: name, kind: .browser, fraction: fraction,
                                         bytesPerSecond: 18_400_000, secondsLeft: Double(24 - i) * 0.9, canCancel: false)]
                try? await Task.sleep(for: .milliseconds(220))
            }
            self?.activity = DownloadActivity(name: name, fraction: 1, count: 1, kind: .browser, finished: true)
            self?.rows = []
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
            self.id = Self.id(for: progress)
        }
        static func id(for progress: Progress) -> String { "p-\(ObjectIdentifier(progress).hashValue)" }
    }

    private func kind(of progress: Progress) -> DownloadKind? {
        let op = progress.fileOperationKind
        if op == .receiving { return Defaults[.downloadWatchAirDrop] ? .airdrop : nil }
        if op == .copying || op == .duplicating { return Defaults[.downloadWatchFinder] ? .copy : nil }
        if op == .downloading || op == .decompressingAfterDownloading { return Defaults[.downloadWatchBrowsers] ? .browser : nil }
        if op == .uploading { return Defaults[.downloadWatchUploads] ? .upload : nil }
        // No kind published: a file progress from a download-ish app.
        return Defaults[.downloadWatchBrowsers] ? .browser : nil
    }

    private func attach(_ progress: Progress) {
        guard Defaults[.downloadActivity], progress.kind == .file, let kind = kind(of: progress) else { return }
        let id = ProgressBox.id(for: progress)
        let url = progress.userInfo[.fileURLKey] as? URL
        let name = url?.lastPathComponent ?? progress.localizedDescription ?? "File"

        var item = Item(name: cleaned(name), fraction: fraction(progress), kind: kind, polled: false,
                        url: url.map(finalURL(for:)))
        // Progress units are bytes for a single file; for multi-file copies they are file counts.
        item.measuresBytes = progress.userInfo[.fileTotalCountKey] == nil && progress.totalUnitCount > 4096
        item.bytesTotal = item.measuresBytes ? Double(progress.totalUnitCount) : nil
        items[id] = item
        progresses[id] = progress

        let obs = progress.observe(\.completedUnitCount, options: [.new]) { [weak self] p, _ in
            let value = p.isIndeterminate || p.totalUnitCount <= 0 ? nil : p.fractionCompleted
            let completed = Double(p.completedUnitCount)
            Task { @MainActor in
                self?.record(id: id, fraction: value, completed: completed)
            }
        }
        observers[id] = [obs]
        publish()
    }

    private func record(id: String, fraction: Double?, completed: Double) {
        guard var item = items[id] else { return }
        item.fraction = fraction
        if item.measuresBytes {
            item.speed.add(completed)
        } else if let fraction {
            item.speed.add(fraction)
        }
        items[id] = item
        publish()
    }

    private func detach(id: String) {
        observers[id] = nil
        progresses[id] = nil
        guard let item = items.removeValue(forKey: id) else { return }
        finish(item)
        publish()
    }

    private func fraction(_ p: Progress) -> Double? {
        p.isIndeterminate || p.totalUnitCount <= 0 ? nil : p.fractionCompleted
    }

    // MARK: ~/Downloads polling

    /// The real ~/Downloads (the sandbox container has its own, empty one).
    nonisolated static var downloadsFolder: URL { realHome.appendingPathComponent("Downloads", isDirectory: true) }

    private nonisolated static let realHome: URL = {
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
            at: dir, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []   // sizes are read below, only for files still downloading
        var seen = Set<String>()
        for url in entries {
            let ext = url.pathExtension.lowercased()
            guard Self.inFlightExtensions.contains(ext) else { continue }
            let id = "f-" + url.lastPathComponent
            seen.insert(id)

            // A published NSProgress for the same file is more precise.
            let base = url.deletingPathExtension().lastPathComponent
            if items.values.contains(where: { !$0.polled && ($0.name == base || $0.name == url.lastPathComponent) }) { continue }

            var bytes = Double((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            var total: Double?
            if ext == "download" {
                // Safari keeps its byte counts in the bundle's Info.plist.
                let plist = url.appendingPathComponent("Info.plist")
                if let data = try? Data(contentsOf: plist),
                   let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                    total = (dict["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.doubleValue
                    bytes = (dict["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.doubleValue ?? bytes
                }
            }
            var item = items[id] ?? Item(name: cleaned(url.lastPathComponent), fraction: nil, kind: .browser, polled: true,
                                         url: finalURL(for: url))
            item.measuresBytes = true
            if let total, total > 0 {
                item.bytesTotal = total
                item.fraction = min(bytes / total, 1)
            }
            item.speed.add(bytes)
            items[id] = item
        }
        for key in items.keys where key.hasPrefix("f-") && !seen.contains(key) {
            if let item = items.removeValue(forKey: key) { finish(item) }
        }
        publish()
    }

    private func clearPolled() {
        let before = items.count
        items = items.filter { !$0.value.polled }
        if items.count != before { publish() }
    }

    // MARK: Time Machine

    private func pollTimeMachine() async {
        guard Defaults[.downloadActivity], Defaults[.downloadWatchTimeMachine] else {
            if items.removeValue(forKey: "tm") != nil { publish() }
            return
        }
        guard let status = await XPCHelperClient.shared.timeMachineStatus() else { return }
        if status.running {
            var item = items["tm"] ?? Item(name: String(localized: "Time Machine backup"), fraction: nil, kind: .backup, polled: true)
            item.fraction = status.percent
            if let percent = status.percent { item.speed.add(percent) }
            items["tm"] = item
        } else if let item = items.removeValue(forKey: "tm") {
            finish(item)
        }
        publish()
    }

    // MARK: Publishing

    private func cleaned(_ name: String) -> String {
        var n = name
        for ext in Self.inFlightExtensions where n.lowercased().hasSuffix("." + ext) {
            n = String(n.dropLast(ext.count + 1))
        }
        return n
    }

    /// `Movie.mp4.crdownload` → `Movie.mp4`, in the same folder.
    private func finalURL(for url: URL) -> URL {
        Self.inFlightExtensions.contains(url.pathExtension.lowercased()) ? url.deletingPathExtension() : url
    }

    private func finish(_ item: Item) {
        if let url = item.url, item.kind != .backup {
            // Browsers rename the temp file a moment after the progress ends.
            Task { [weak self] in
                for _ in 0..<6 {
                    if FileManager.default.fileExists(atPath: url.path) {
                        self?.record(finished: FinishedDownload(name: url.lastPathComponent, url: url, kind: item.kind))
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
        guard items.isEmpty else { return }
        activity = DownloadActivity(name: item.name, fraction: 1, count: 1, kind: item.kind, finished: true)
        finishTask?.cancel()
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, let self else { return }
            if self.items.isEmpty { self.activity = nil }
        }
    }

    private func record(finished original: FinishedDownload) {
        guard !recent.contains(where: { $0.url == original.url }) else { return }
        var finished = original
        if Defaults[.downloadAutoSort], finished.kind == .browser, let sorted = sort(finished.url) {
            finished.url = sorted
            finished.name = sorted.lastPathComponent
        }
        recent.insert(finished, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
        if Defaults[.downloadAutoShelf], finished.kind != .upload, let provider = NSItemProvider(contentsOf: finished.url) {
            ShelfStateViewModel.shared.load([provider])
        }
    }

    private func publish() {
        publishRows()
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

    private func publishRows() {
        guard demoTask == nil else { return }
        let next = items.map { id, item -> DownloadRow in
            var bytesPerSecond: Double?
            var secondsLeft: TimeInterval?
            if item.measuresBytes {
                bytesPerSecond = item.speed.unitsPerSecond
                if let total = item.bytesTotal, let fraction = item.fraction {
                    secondsLeft = item.speed.eta(remaining: total * (1 - fraction))
                }
            } else if let fraction = item.fraction {
                secondsLeft = item.speed.eta(remaining: 1 - fraction)
            }
            return DownloadRow(id: id, name: item.name, kind: item.kind, fraction: item.fraction,
                               bytesPerSecond: bytesPerSecond, secondsLeft: secondsLeft,
                               canCancel: progresses[id]?.isCancellable == true)
        }
        .sorted { $0.id < $1.id }
        if next != rows { rows = next }
    }
}
