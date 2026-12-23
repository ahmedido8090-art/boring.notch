//
//  NotchFeedback.swift
//  boringNotch
//
//  The notch's sense of touch and sound: one place that decides, for each thing
//  that happens (it opens, a file lands, something is copied...), whether to tap
//  the trackpad and whether to play a sound. The decision is a pure function so
//  it can be tested; firing it is the only side effect.
//

import AppKit
import Defaults
import Foundation

enum FeedbackEvent: String, CaseIterable, Identifiable {
    case open, close, trackChange, drop, copy, pin, deviceConnect, notification

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: String(localized: "Notch opens")
        case .close: String(localized: "Notch closes")
        case .trackChange: String(localized: "Track changes")
        case .drop: String(localized: "File lands")
        case .copy: String(localized: "Copied")
        case .pin: String(localized: "Pinned")
        case .deviceConnect: String(localized: "Device connects")
        case .notification: String(localized: "Notification arrives")
        }
    }
}

enum HapticStrength: String, CaseIterable, Identifiable, Defaults.Serializable {
    case off, subtle, firm

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .subtle: String(localized: "Subtle")
        case .firm: String(localized: "Firm")
        }
    }
}

enum HapticKind: Equatable { case alignment, generic, levelChange }

enum SoundPack: String, CaseIterable, Identifiable, Defaults.Serializable {
    case soft, glass, mechanical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: String(localized: "Soft")
        case .glass: String(localized: "Glass")
        case .mechanical: String(localized: "Mechanical")
        }
    }

    /// macOS system sounds, so nothing is bundled. nil = silent for that event.
    func sound(for event: FeedbackEvent) -> String? {
        switch (self, event) {
        case (.soft, .open): "Pop"
        case (.soft, .close): nil
        case (.soft, .trackChange): nil
        case (.soft, .drop): "Tink"
        case (.soft, .copy): "Tink"
        case (.soft, .pin): "Pop"
        case (.soft, .deviceConnect): "Blow"
        case (.soft, .notification): "Bottle"
        case (.glass, .open): "Glass"
        case (.glass, .close): nil
        case (.glass, .trackChange): nil
        case (.glass, .drop): "Hero"
        case (.glass, .copy): "Glass"
        case (.glass, .pin): "Glass"
        case (.glass, .deviceConnect): "Purr"
        case (.glass, .notification): "Ping"
        case (.mechanical, .open): "Morse"
        case (.mechanical, .close): "Morse"
        case (.mechanical, .trackChange): "Funk"
        case (.mechanical, .drop): "Submarine"
        case (.mechanical, .copy): "Tink"
        case (.mechanical, .pin): "Tink"
        case (.mechanical, .deviceConnect): "Sosumi"
        case (.mechanical, .notification): "Basso"
        }
    }
}

struct FeedbackPlan: Equatable {
    var haptic: HapticKind?
    var sound: String?
    var volume: Float
}

enum NotchFeedback {
    /// Which haptic suits the event at a strength.
    static func haptic(for event: FeedbackEvent, strength: HapticStrength) -> HapticKind? {
        guard strength != .off else { return nil }
        switch event {
        case .open, .drop, .deviceConnect, .notification: return strength == .firm ? .levelChange : .alignment
        case .close, .copy, .pin: return .alignment
        case .trackChange: return strength == .firm ? .generic : .alignment
        }
    }

    /// What to do for an event given every setting. Pure.
    static func plan(
        for event: FeedbackEvent, hapticsOn: Bool, strength: HapticStrength,
        soundsOn: Bool, pack: SoundPack, volume: Double, eventSoundOn: Bool = true
    ) -> FeedbackPlan {
        FeedbackPlan(
            haptic: hapticsOn ? haptic(for: event, strength: strength) : nil,
            sound: soundsOn && eventSoundOn ? pack.sound(for: event) : nil,
            volume: Float(min(max(volume, 0), 1)))
    }

    /// Don't repeat the same event inside this window (a drag can land many files at once).
    static let minimumGap: TimeInterval = 0.12
    nonisolated(unsafe) private static var lastFired: [FeedbackEvent: Date] = [:]

    static func shouldFire(_ event: FeedbackEvent, now: Date, last: [FeedbackEvent: Date]) -> Bool {
        guard let previous = last[event] else { return true }
        return now.timeIntervalSince(previous) >= minimumGap
    }

    /// Fires an event's feedback if the features are on.
    @MainActor
    static func fire(_ event: FeedbackEvent) {
        let now = Date()
        guard shouldFire(event, now: now, last: lastFired) else { return }
        lastFired[event] = now
        run(plan(
            for: event,
            hapticsOn: Defaults[.enableHaptics] && FeatureFlag.hapticFeedback.isEnabled,
            strength: Defaults[.hapticStrength],
            soundsOn: FeatureFlag.soundEffects.isEnabled,
            pack: Defaults[.soundPack],
            volume: Defaults[.soundVolume],
            eventSoundOn: !Defaults[.mutedFeedbackEvents].contains(event.rawValue)))
    }

    /// Callable from anywhere; hops to the main thread.
    nonisolated static func post(_ event: FeedbackEvent) {
        Task { @MainActor in fire(event) }
    }

    /// For the Settings previews: plays an event whatever the switches say, at the chosen strength and pack.
    @MainActor
    static func preview(_ event: FeedbackEvent, strength: HapticStrength, pack: SoundPack, volume: Double, sound: Bool = true) {
        run(plan(for: event, hapticsOn: true, strength: strength, soundsOn: sound, pack: pack, volume: volume))
    }

    @MainActor
    private static func run(_ plan: FeedbackPlan) {
        if let haptic = plan.haptic {
            let pattern: NSHapticFeedbackManager.FeedbackPattern = switch haptic {
            case .alignment: .alignment
            case .generic: .generic
            case .levelChange: .levelChange
            }
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
        if let name = plan.sound, plan.volume > 0, let sound = NSSound(named: NSSound.Name(name)) {
            sound.stop()
            sound.volume = plan.volume
            sound.play()
        }
    }
}

extension Defaults.Keys {
    static let hapticStrength = Key<HapticStrength>("hapticStrength", default: .subtle)
    static let soundPack = Key<SoundPack>("soundPack", default: .soft)
    static let soundVolume = Key<Double>("soundVolume", default: 0.4)
    /// Events the user silenced individually (raw values of FeedbackEvent).
    static let mutedFeedbackEvents = Key<[String]>("mutedFeedbackEvents", default: [])
}
