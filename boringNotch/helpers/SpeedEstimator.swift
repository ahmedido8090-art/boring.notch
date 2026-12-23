//
//  SpeedEstimator.swift
//  boringNotch
//
//  Smooths a stream of (progress, time) samples into a transfer speed and a
//  time-remaining estimate. Pure value type so it is easy to test.
//

import Foundation

struct SpeedEstimator: Equatable {
    /// How much of each new reading to trust (0…1). Lower = steadier number.
    var smoothing = 0.3
    /// Readings closer together than this are merged into the next one.
    var minimumInterval: TimeInterval = 0.5

    private(set) var unitsPerSecond: Double?
    private var lastValue: Double?
    private var lastTime: Date?

    mutating func add(_ value: Double, at time: Date = Date()) {
        guard let previousValue = lastValue, let previousTime = lastTime else {
            lastValue = value
            lastTime = time
            return
        }
        let dt = time.timeIntervalSince(previousTime)
        guard dt >= minimumInterval else { return }
        let instant = max(0, (value - previousValue) / dt)
        unitsPerSecond = unitsPerSecond.map { $0 + smoothing * (instant - $0) } ?? instant
        lastValue = value
        lastTime = time
    }

    /// Seconds until `remaining` units are done, nil while the speed is unknown or zero.
    func eta(remaining: Double) -> TimeInterval? {
        guard let speed = unitsPerSecond, speed > 0.01, remaining >= 0 else { return nil }
        return remaining / speed
    }
}

enum TransferFormat {
    static func speed(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    /// "12 s left", "3 min left", "1 h 5 min left".
    static func remaining(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        switch s {
        case ..<60: return String(localized: "\(max(s, 1)) s left")
        case ..<3600: return String(localized: "\((s + 59) / 60) min left")
        default: return String(localized: "\(s / 3600) h \((s % 3600) / 60) min left")
        }
    }
}
