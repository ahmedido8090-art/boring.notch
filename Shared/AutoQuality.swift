//
//  AutoQuality.swift
//  Shared
//
//  Picks a picture quality for the watching side. The signal is how far the picture's travel time rises above the best it has
//  managed lately (that rise is data queuing up in the network), plus the picture rate falling short. Three bad seconds in a
//  row step down; a long calm stretch steps up, but never back into a level that just failed. The Python companion has the
//  same rules (bn_features.AutoQuality): keep them in step.
//

import Foundation

struct AutoQuality {
    static let ladder: [PCQuality] = [.fast, .balanced, .sharp]
    static let badAboveBaselineMs = 130.0
    static let goodBelowBaselineMs = 40.0
    static let badSecondsToStepDown = 3
    static let goodSecondsToStepUp = 25
    static let minSecondsBetweenChanges = 30.0
    static let retryAfterFailureSeconds = 120.0

    private(set) var level: PCQuality = .balanced
    private var recent: [Double] = []
    private var bad = 0
    private var good = 0
    private var lastChange = -Double.infinity
    private var blockedUntil: [PCQuality: Double] = [:]

    mutating func reset(to level: PCQuality = .balanced) {
        self = AutoQuality()
        self.level = level
    }

    /// Call once a second while watching. `transitMs` is the average travel time that second (nil if no pictures came);
    /// `fpsShort` says the picture rate fell well short of what the sender was asked for. Returns the new level when it changes.
    /// `badAboveMs` can be lowered (the sound's cushion, less a margin): audio shares the connection with the picture,
    /// so queuing that the picture could stand would already starve it. `stressed` marks a second in which the sound ran dry.
    mutating func feed(transitMs: Double?, fpsShort: Bool, stressed: Bool = false, badAboveMs: Double = AutoQuality.badAboveBaselineMs, at now: Double) -> PCQuality? {
        if let transitMs {
            recent.append(transitMs)
            if recent.count > 90 { recent.removeFirst() }
        }
        let above = transitMs.map { $0 - (recent.min() ?? $0) } ?? 0
        let isBad = fpsShort || stressed || above > badAboveMs
        let isGood = !fpsShort && !stressed && transitMs != nil && above < Self.goodBelowBaselineMs
        bad = isBad ? bad + 1 : 0
        good = isGood ? good + 1 : 0
        guard let index = Self.ladder.firstIndex(of: level) else { return nil }
        if bad >= Self.badSecondsToStepDown, index > 0 {
            blockedUntil[level] = now + Self.retryAfterFailureSeconds
            return change(to: Self.ladder[index - 1], at: now)
        }
        if good >= Self.goodSecondsToStepUp, index < Self.ladder.count - 1, now - lastChange >= Self.minSecondsBetweenChanges {
            let next = Self.ladder[index + 1]
            if (blockedUntil[next] ?? 0) <= now { return change(to: next, at: now) }
        }
        return nil
    }

    private mutating func change(to new: PCQuality, at now: Double) -> PCQuality {
        level = new
        lastChange = now
        bad = 0
        good = 0
        recent = []  // a new stream: measure its best from scratch
        return new
    }
}
