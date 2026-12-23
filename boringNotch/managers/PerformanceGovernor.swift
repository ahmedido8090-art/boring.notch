//
//  PerformanceGovernor.swift
//  boringNotch
//
//  Decides how hard the always-on effects (the visualizer, the screen-edge
//  glow, audio capture) are allowed to work:
//  • Battery saver: on battery, in Low Power Mode or when the Mac runs hot,
//    animation drops from 60 to 30 fps and the edge glow turns off.
//  • Capture gate: nothing is on screen to look at while the displays sleep or
//    the session is locked, so the audio tap and its FFT are paused then.
//

import AppKit
import Combine
import Defaults
import Foundation
import IOKit.ps

enum PerformanceMode: String, CaseIterable, Identifiable, Defaults.Serializable {
    /// Saver only while on battery, in Low Power Mode, or hot.
    case auto
    case full
    case saver

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .full: String(localized: "Always full speed")
        case .saver: String(localized: "Always battery saver")
        }
    }
}

@MainActor
final class PerformanceGovernor: ObservableObject {
    static let shared = PerformanceGovernor()

    /// True while the effects should run light.
    @Published private(set) var saving = false
    /// False while nobody can see the notch (displays asleep, screen locked).
    @Published private(set) var captureAllowed = true

    var frameInterval: Double { saving ? 1.0 / 30 : 1.0 / 60 }

    private var started = false
    private var screensAsleep = false
    private var locked = false
    private var cancellables = Set<AnyCancellable>()
    private var batteryObserver: Int?

    /// The saver decision, separated out so it can be tested.
    nonisolated static func shouldSave(
        mode: PerformanceMode, onBattery: Bool, lowPowerMode: Bool, thermal: ProcessInfo.ThermalState
    ) -> Bool {
        switch mode {
        case .full: false
        case .saver: true
        case .auto: onBattery || lowPowerMode || thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        }
    }

    func start() {
        guard !started else { return }
        started = true

        Defaults.publisher(.performanceMode)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        center.publisher(for: .NSProcessInfoPowerStateDidChange)
            .merge(with: center.publisher(for: ProcessInfo.thermalStateDidChangeNotification))
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        batteryObserver = BatteryActivityManager.shared.addObserver { [weak self] event in
            if case .powerSourceChanged = event { Task { @MainActor in self?.refresh() } }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            workspace.publisher(for: name)
                .sink { [weak self] _ in self?.screensAsleep = asleep; self?.refresh() }
                .store(in: &cancellables)
        }
        let distributed = DistributedNotificationCenter.default()
        for (name, isLocked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributed.publisher(for: Notification.Name(name))
                .sink { [weak self] _ in self?.locked = isLocked; self?.refresh() }
                .store(in: &cancellables)
        }
        refresh()
    }

    private func refresh() {
        let save = Self.shouldSave(
            mode: Defaults[.performanceMode], onBattery: Self.onBattery(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermal: ProcessInfo.processInfo.thermalState)
        if save != saving { saving = save }
        let allowed = !(screensAsleep || locked)
        if allowed != captureAllowed { captureAllowed = allowed }
    }

    private static func onBattery() -> Bool {
        guard let type = IOPSGetProvidingPowerSourceType(nil)?.takeRetainedValue() as String? else { return false }
        return type == kIOPSBatteryPowerValue
    }
}
