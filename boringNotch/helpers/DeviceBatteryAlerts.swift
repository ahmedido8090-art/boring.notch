//
//  DeviceBatteryAlerts.swift
//  boringNotch
//
//  Decides when a connected Bluetooth device deserves a "battery low" or
//  "fully charged" banner from successive battery readings. Pure value type.
//

import Foundation

struct DeviceBatteryTracker: Equatable {
    enum Alert: Equatable {
        /// `minutesLeft` is a guess from how fast it has been draining (nil until there's enough history).
        case low(level: Int, minutesLeft: Int?)
        /// Which parts just reached 100% ("left", "right", "case", "main"); several can at once.
        case charged(parts: [String])
    }

    private struct Reading: Equatable {
        var time: Date
        var level: Int
    }

    /// Warn when the weakest part drops to these levels (each at most once per discharge).
    static let thresholds = [20, 10]
    /// Above this, the next discharge may warn again.
    static let rearmLevel = 30

    private var warned: Set<Int> = []
    private var lastPrimary: Int?
    private var history: [Reading] = []
    /// Last known level of each part. A part that stops reporting (the case often does) keeps its
    /// old value, so it isn't mistaken for a fresh start.
    private var lastLevels: [String: Int] = [:]
    /// Drain rate (%/hour) remembered from earlier sessions, blended with what's measured now.
    private(set) var learnedRate: Double?

    init(learnedRate: Double? = nil) {
        self.learnedRate = learnedRate
    }
    private static let historyLimit = 24
    /// Readings must span at least this long before a drain rate is believed.
    private static let minimumSpan: TimeInterval = 8 * 60

    /// What the device's charge amounts to: the single battery, or the weaker earbud.
    /// (The case is ignored: a flat case doesn't stop the buds playing.)
    static func primaryLevel(_ levels: [String: Int]) -> Int? {
        if let main = levels["main"] { return main }
        let buds = [levels["left"], levels["right"]].compactMap { $0 }
        return buds.min()
    }

    /// Feed a reading; returns an alert only when something changed.
    mutating func evaluate(_ levels: [String: Int], at now: Date = Date()) -> Alert? {
        let chargedParts = ["left", "right", "case", "main"].filter { part in
            guard let now = levels[part], now == 100, let before = lastLevels[part] else { return false }
            return before < 100
        }
        for (part, value) in levels { lastLevels[part] = value }
        guard let level = Self.primaryLevel(levels) else {
            return chargedParts.isEmpty ? nil : .charged(parts: chargedParts)
        }
        defer { lastPrimary = level }
        record(level, at: now)

        if level >= Self.rearmLevel { warned.removeAll() }
        if !chargedParts.isEmpty { return .charged(parts: chargedParts) }

        // The deepest threshold crossed that hasn't been announced yet.
        guard let threshold = Self.thresholds.filter({ level <= $0 && !warned.contains($0) }).min() else { return nil }
        warned.formUnion(Self.thresholds.filter { $0 >= threshold })
        return .low(level: level, minutesLeft: minutesLeft(from: level))
    }

    // MARK: Drain estimate

    private mutating func record(_ level: Int, at time: Date) {
        // A rise means it was charged: the old slope no longer says anything.
        if let last = history.last, level > last.level + 1 { history.removeAll() }
        history.append(Reading(time: time, level: level))
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        // Fold a believable measurement into the remembered rate (60/40), so one odd session
        // can't swing it.
        if let measured = drainPerHour, measured < 60 {
            learnedRate = learnedRate.map { $0 * 0.6 + measured * 0.4 } ?? measured
        }
    }

    /// Percent lost per hour, from a least-squares line through the readings
    /// (nil without enough spread or when the level isn't falling).
    var drainPerHour: Double? {
        guard let first = history.first, let last = history.last, history.count >= 3,
              last.time.timeIntervalSince(first.time) >= Self.minimumSpan else { return nil }
        let xs = history.map { $0.time.timeIntervalSince(first.time) / 3600 }
        let ys = history.map { Double($0.level) }
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let variance = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard variance > 0 else { return nil }
        let slope = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / variance
        return slope < -0.5 ? -slope : nil
    }

    /// Minutes until empty at the current drain rate, rounded to 5 so it doesn't look falsely precise.
    func minutesLeft(from level: Int) -> Int? {
        Self.minutes(level: level, rate: drainPerHour ?? learnedRate)
    }

    static func minutes(level: Int, rate: Double?) -> Int? {
        guard let rate, rate > 0 else { return nil }
        let minutes = Double(level) / rate * 60
        guard minutes.isFinite, minutes < 24 * 60 else { return nil }
        return max(5, Int((minutes / 5).rounded()) * 5)
    }

    static func describe(minutes: Int) -> String {
        minutes < 60
            ? String(localized: "about \(minutes) min left")
            : String(localized: "about \(minutes / 60) h \(minutes % 60) min left")
    }

    static func describeWorks(minutes: Int) -> String {
        minutes < 60
            ? String(localized: "works for about \(minutes) min")
            : String(localized: "works for about \(minutes / 60) h \(minutes % 60) min")
    }

    /// "Left earbud", "Case"... for the charge-complete banner.
    static func describeCharged(parts: [String]) -> String {
        let names = parts.map { part -> String in
            switch part {
            case "left": String(localized: "Left earbud")
            case "right": String(localized: "Right earbud")
            case "case": String(localized: "Case")
            default: String(localized: "Battery")
            }
        }
        return ListFormatter.localizedString(byJoining: names) + " " + String(localized: "fully charged")
    }

    /// Record a reading without alerting (the banner already shows it).
    mutating func prime(_ levels: [String: Int]) {
        _ = evaluate(levels)
    }
}
