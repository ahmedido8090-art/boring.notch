//
//  SettingsTools.swift
//  boringNotch
//
//  Housekeeping for the settings themselves: back them up to a file and restore
//  them, reset one feature to its defaults, remember which features you changed
//  lately, and show what the app is costing right now.
//
//  Data that isn't a setting is never exported or reset: remembered per-device
//  volumes and battery drain rates, the tour version, and the change log.
//

import AppKit
import Combine
import Defaults
import Foundation

enum SettingsTools {
    /// Keys that hold remembered data rather than preferences.
    static let dataKeys: Set<String> = ["deviceVolumes", "deviceDrainRates", "featureTourSeen", "recentSettingChanges", SettingsMigration.versionKey]
    /// Keys in the app's defaults domain that belong to the system or to Sparkle, not to us.
    private static let foreignPrefixes = ["NS", "SU", "Apple", "com.apple", "WebKit", "AK", "NavPanel", "MetricKit"]

    static func isSetting(_ key: String) -> Bool {
        !dataKeys.contains(key) && !foreignPrefixes.contains { key.hasPrefix($0) }
    }

    /// The app's own preferences as stored right now.
    static func currentSettings(domain: String = Bundle.main.bundleIdentifier ?? "") -> [String: Any] {
        (UserDefaults.standard.persistentDomain(forName: domain) ?? [:]).filter { isSetting($0.key) }
    }

    // MARK: Export / import

    /// The file carries the schema version it was written at, so a newer build can upgrade it on import.
    static func exportData(settings: [String: Any] = currentSettings()) throws -> Data {
        var stamped = settings
        stamped[SettingsMigration.versionKey] = SettingsMigration.currentVersion
        return try PropertyListSerialization.data(fromPropertyList: stamped, format: .xml, options: 0)
    }

    /// Applies a backup; returns how many settings it set.
    @discardableResult
    static func importData(_ data: Data, into defaults: UserDefaults = .standard) throws -> Int {
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw FileActionError.failed("Not a settings backup")
        }
        // A backup with no version predates versioning: treat it as version 0 and upgrade it.
        let version = (plist[SettingsMigration.versionKey] as? Int) ?? 0
        let upgraded = SettingsMigration.upgrade(plist, from: version)
        var applied = 0
        for (key, value) in upgraded where isSetting(key) {
            defaults.set(value, forKey: key)
            applied += 1
        }
        return applied
    }

    @MainActor
    static func exportToFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Boring Notch Settings.plist"
        panel.allowedContentTypes = [.propertyList]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? exportData().write(to: url)
    }

    @MainActor
    static func importFromFile() -> Int? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return nil }
        return try? importData(data)
    }

    // MARK: Features ↔ keys

    /// Which settings belong to which feature (by key prefix). The longest matching prefix wins, so
    /// "notchVisualizerEdgeGlow" belongs to the glow, not to the visualizer.
    static let featurePrefixes: [String: [String]] = [
        "visualizer": ["showNotchVisualizer", "realtimeAudioWaveform", "notchVisualizer"],
        "lyrics": ["notchVisualizerLyric"],
        "glow": ["notchVisualizerEdgeGlow", "notchVisualizerGlow"],
        "performance": ["performanceMode"],
        "notifications": ["notification"],
        "devices": ["device"],
        "osd": ["osd", "inlineOSD", "showOpenNotchOSD"],
        "clipboard": ["clipboard"],
        "downloads": ["download"],
        "dropzone": ["dropZone"],
        "buddy": ["buddy"],
        "toast": ["trackChangeToast"],
    ]

    static func owner(of key: String, in map: [String: [String]] = featurePrefixes) -> String? {
        var best: (id: String, length: Int)?
        for (id, prefixes) in map {
            for prefix in prefixes where key.hasPrefix(prefix) && prefix.count > (best?.length ?? 0) {
                best = (id, prefix.count)
            }
        }
        return best?.id
    }

    static func canReset(_ featureID: String) -> Bool { featurePrefixes[featureID] != nil }

    /// How many stored settings a reset would clear, so the confirmation can say so.
    static func resetCount(feature id: String, keys: [String]? = nil) -> Int {
        (keys ?? Array(currentSettings().keys)).filter { isSetting($0) && owner(of: $0) == id }.count
    }

    /// Removes the stored value of every setting the feature owns, so each falls back to its default.
    @discardableResult
    static func reset(feature id: String, defaults: UserDefaults = .standard, keys: [String]? = nil) -> Int {
        let all = keys ?? Array(currentSettings().keys)
        let mine = all.filter { isSetting($0) && owner(of: $0) == id }
        mine.forEach { defaults.removeObject(forKey: $0) }
        return mine.count
    }
}

/// Remembers when each feature's settings last changed (kept in memory and mirrored to disk).
@MainActor
final class RecentSettingChanges: ObservableObject {
    static let shared = RecentSettingChanges()

    @Published private(set) var changes: [(id: String, date: Date)] = []
    private var snapshot: [String: NSObject] = [:]
    private var task: Task<Void, Never>?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        snapshot = Self.snapshotNow()
        let stored = UserDefaults.standard.dictionary(forKey: "recentSettingChanges") as? [String: Double] ?? [:]
        changes = stored.map { ($0.key, Date(timeIntervalSince1970: $0.value)) }.sorted { $0.date > $1.date }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleDiff() }
        }
    }

    private static func snapshotNow() -> [String: NSObject] {
        SettingsTools.currentSettings().compactMapValues { $0 as? NSObject }
    }

    private func scheduleDiff() {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled, let self else { return }
            let now = Self.snapshotNow()
            var touched = Set<String>()
            for key in Set(now.keys).union(snapshot.keys) where now[key] != snapshot[key] {
                if let id = SettingsTools.owner(of: key) { touched.insert(id) }
            }
            snapshot = now
            guard !touched.isEmpty else { return }
            var map = Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0.date) })
            for id in touched { map[id] = Date() }
            changes = map.map { ($0.key, $0.value) }.sorted { $0.date > $1.date }
            UserDefaults.standard.set(map.mapValues(\.timeIntervalSince1970), forKey: "recentSettingChanges")
        }
    }
}

/// CPU and memory the app is using, sampled while a settings page is looking.
@MainActor
final class AppCostMonitor: ObservableObject {
    @Published private(set) var cpuPercent = 0.0
    @Published private(set) var memoryMB = 0.0
    private var timer: Timer?
    private var lastCPU: Double?
    private var lastWall: Date?

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lastCPU = nil
        lastWall = nil
    }

    private func sample() {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        let cpu = seconds(usage.ru_utime) + seconds(usage.ru_stime)
        let wall = Date()
        if let lastCPU, let lastWall, wall.timeIntervalSince(lastWall) > 0.2 {
            cpuPercent = max(0, (cpu - lastCPU) / wall.timeIntervalSince(lastWall) * 100)
        }
        lastCPU = cpu
        lastWall = wall

        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        if result == KERN_SUCCESS { memoryMB = Double(info.phys_footprint) / 1_048_576 }
    }
}
