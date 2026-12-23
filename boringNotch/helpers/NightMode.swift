//
//  NightMode.swift
//  boringNotch
//
//  Softens the notch's glow and visualizer at night so they don't light up a dark
//  room. When "night" is decided by a schedule, the dimming eases in and out over
//  half an hour instead of switching. The Mac's ambient light sensor has no public
//  API, so the decision comes from the clock and, optionally, the system's Dark Mode.
//

import AppKit
import Defaults
import Foundation

enum NightModeSetting: String, CaseIterable, Identifiable, Defaults.Serializable {
    case off, schedule, darkAppearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .schedule: String(localized: "At night (schedule)")
        case .darkAppearance: String(localized: "Whenever Dark Mode is on")
        }
    }
}

enum NightMode {
    /// 0 = full daytime strength, 1 = fully night. Pure.
    /// `startMinute`/`endMinute` are minutes after midnight; the window may cross midnight.
    static func amount(setting: NightModeSetting, minuteOfDay: Double, startMinute: Int, endMinute: Int,
                       rampMinutes: Double = 30, darkAppearance: Bool) -> Double {
        switch setting {
        case .off: return 0
        case .darkAppearance: return darkAppearance ? 1 : 0
        case .schedule:
            guard startMinute != endMinute else { return 0 }
            let start = Double(startMinute), end = Double(endMinute)
            // Distance, in minutes, into the window (nil when outside it) and how long the window is.
            func into(_ minute: Double) -> Double? {
                let length = (end - start + 1440).truncatingRemainder(dividingBy: 1440)
                let offset = (minute - start + 1440).truncatingRemainder(dividingBy: 1440)
                return offset <= length ? offset : nil
            }
            let length = (end - start + 1440).truncatingRemainder(dividingBy: 1440)
            guard let inside = into(minuteOfDay) else { return 0 }
            let ramp = max(1, min(rampMinutes, length / 2))
            let fadeIn = min(1, inside / ramp)
            let fadeOut = min(1, (length - inside) / ramp)
            let eased = min(fadeIn, fadeOut)
            return eased * eased * (3 - 2 * eased)
        }
    }

    /// The strength multiplier for effects: 1 by day, down to `dimTo` at night.
    static func factor(amount: Double, dimTo: Double) -> Double {
        1 - amount * (1 - min(max(dimTo, 0.1), 1))
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Double {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(parts.hour ?? 0) * 60 + Double(parts.minute ?? 0) + Double(parts.second ?? 0) / 60
    }

    /// The factor right now, honouring the feature switch.
    @MainActor
    static var currentFactor: Double {
        guard FeatureFlag.nightMode.isEnabled else { return 1 }
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let amount = amount(setting: Defaults[.nightModeSetting], minuteOfDay: minuteOfDay(Date()),
                            startMinute: Defaults[.nightStartMinute], endMinute: Defaults[.nightEndMinute], darkAppearance: dark)
        return factor(amount: amount, dimTo: Defaults[.nightDimLevel])
    }
}

extension Defaults.Keys {
    static let nightModeSetting = Key<NightModeSetting>("nightModeSetting", default: .schedule)
    static let nightStartMinute = Key<Int>("nightStartMinute", default: 21 * 60)
    static let nightEndMinute = Key<Int>("nightEndMinute", default: 7 * 60)
    /// How strong effects stay at night (1 = unchanged).
    static let nightDimLevel = Key<Double>("nightDimLevel", default: 0.55)
}

/// Keeps the current factor fresh without recomputing it every frame.
@MainActor
final class NightModeClock: ObservableObject {
    static let shared = NightModeClock()
    @Published private(set) var factor: Double = 1
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let new = NightMode.currentFactor
        if abs(new - factor) > 0.001 { factor = new }
    }
}
