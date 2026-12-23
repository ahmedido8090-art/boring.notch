//
//  DeviceConnectionMonitor.swift
//  boringNotch
//
//  Turns audio devices connecting and disconnecting (AirPods, Bluetooth
//  speakers, USB headsets) into banners for the NotchBannerCenter. CoreAudio
//  tells us when a device appears or goes away; battery levels come from the
//  unsandboxed XPC helper, which can read Bluetooth state.
//

import AppKit
import Combine
import CoreAudio
import Defaults
import Foundation

@MainActor
final class DeviceConnectionMonitor {
    static let shared = DeviceConnectionMonitor()

    private let routes = AudioRouteManager.shared
    private let center = NotchBannerCenter.shared
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    /// Devices (by name) seen on the last refresh, `nil` until the first one,
    /// which only sets the baseline — nothing "connects" at launch.
    private var known: [String: AudioOutputDevice]?
    /// macOS re-announces devices after sleep; stay quiet while it settles.
    private var quietUntil = Date.distantPast
    private var lastShown: [String: Date] = [:]
    private var batteryTasks: [String: Task<Void, Never>] = [:]
    private var disconnectTasks: [String: Task<Void, Never>] = [:]
    private var trackers: [String: DeviceBatteryTracker] = [:]
    /// How often connected Bluetooth devices are asked for their battery.
    /// Each read runs system_profiler, so this stays leisurely.
    private static let batteryPollInterval: Duration = .seconds(300)
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    private init() {}

    func start() {
        guard !started else { return }
        started = true

        routes.$devices
            .sink { [weak self] devices in self?.devicesChanged(devices) }
            .store(in: &cancellables)

        // macOS draws its own "AirPods Connected" pill, which clashes with
        // ours. Keep the helper told whether to hide it: on change, and
        // periodically so a relaunched helper picks the setting back up.
        Defaults.publisher(.deviceBanners)
            .sink { change in XPCHelperClient.shared.setSmartRoutingBannerSuppressed(change.newValue) }
            .store(in: &cancellables)
        Task { @MainActor in
            while true {
                XPCHelperClient.shared.setSmartRoutingBannerSuppressed(Defaults[.deviceBanners])
                try? await Task.sleep(for: .seconds(5))
            }
        }

        let refresh: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.routes.refreshDevices() }
        }
        listenerBlock = refresh
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, refresh
            )
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.quietUntil = Date().addingTimeInterval(10) }
        }

        #if DEBUG
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.boringNotch.debugTestDevice"), object: nil, queue: .main
        ) { [weak self] note in
            let disconnect = (note.userInfo?["event"] as? String) == "disconnect"
            Task { @MainActor in self?.showTest(disconnect: disconnect) }
        }
        #endif

        Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.batteryPollInterval)
                await self?.pollBatteries()
            }
        }

        routes.refreshDevices()
    }

    /// Settings "Send test" button.
    func showTest(disconnect: Bool = false) {
        #if DEBUG
        let testDuration: TimeInterval? = 25   // time to try gestures on it
        #else
        let testDuration: TimeInterval? = nil
        #endif
        let name = "AirPods Pro"
        if disconnect {
            submit(DeviceBanner(
                event: .disconnected, name: name, symbol: "airpodspro",
                fallbackOutput: "MacBook Pro Speakers", battery: .init()
            ), id: Self.bannerID(name), duration: testDuration)
        } else {
            submit(DeviceBanner(
                event: .connected, name: name, symbol: "airpodspro", fallbackOutput: nil,
                battery: .init(left: 86, right: 90, caseLevel: 18, main: nil)
            ), id: Self.bannerID(name), duration: testDuration)
        }
    }

    // MARK: Diffing

    private static func isEligible(_ device: AudioOutputDevice) -> Bool {
        switch device.transportType {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
             kAudioDeviceTransportTypeUSB:
            return true
        default:
            return false
        }
    }

    private static func isBluetooth(_ device: AudioOutputDevice) -> Bool {
        device.transportType == kAudioDeviceTransportTypeBluetooth
            || device.transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func bannerID(_ name: String) -> String { "device:\(name)" }

    private func devicesChanged(_ devices: [AudioOutputDevice]) {
        let current = Dictionary(
            devices.filter(Self.isEligible).map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        defer { known = current }
        // The first list (and any list during the post-wake settle) only
        // sets the baseline.
        guard let previous = known, Date() >= quietUntil else { return }
        guard Defaults[.deviceBanners] else { return }

        for (name, device) in current where previous[name] == nil {
            connected(device)
        }
        for (name, device) in previous where current[name] == nil {
            disconnected(device)
        }
    }

    private func connected(_ device: AudioOutputDevice) {
        // It came back before the disconnect banner was due.
        disconnectTasks.removeValue(forKey: device.name)?.cancel()
        guard shouldShow(name: device.name, event: "connected") else { return }
        let base = DeviceBanner(
            event: .connected, name: device.name, symbol: device.iconName,
            fallbackOutput: nil, battery: .init()
        )
        guard Self.isBluetooth(device) else {
            submit(base, id: Self.bannerID(device.name))
            return
        }

        // Drop the banner straight away, then fill in the battery rings once
        // the drop animation has settled: reading them needs a heavy
        // system_profiler run that must not land mid-animation. AirPods report
        // their levels a few seconds after connecting, so keep trying and
        // update the banner in place.
        submit(base, id: Self.bannerID(device.name))
        batteryTasks[device.name]?.cancel()
        batteryTasks[device.name] = Task { [weak self] in
            var banner = base
            for delay in [1.5, 2.5, 3.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                let levels = await XPCHelperClient.shared.bluetoothBattery(forDeviceNamed: device.name)
                guard !Task.isCancelled else { return }
                if let levels, !levels.isEmpty {
                    _ = self.evaluate(levels, for: device.name)
                    banner.minutesLeft = DeviceBatteryTracker.primaryLevel(levels).flatMap {
                        DeviceBatteryTracker.minutes(level: $0, rate: self.trackers[device.name]?.learnedRate)
                    }
                    banner.battery = .init(
                        left: levels["left"], right: levels["right"],
                        caseLevel: levels["case"], main: levels["main"]
                    )
                    self.submit(banner, id: Self.bannerID(device.name), updateOnly: true)
                    return
                }
            }
        }
    }

    /// Feeds a reading to the device's tracker (created with its remembered drain rate) and saves any
    /// newly learned rate to disk.
    private func evaluate(_ levels: [String: Int], for name: String) -> DeviceBatteryTracker.Alert? {
        var tracker = trackers[name] ?? DeviceBatteryTracker(learnedRate: Defaults[.deviceDrainRates][name])
        let alert = tracker.evaluate(levels)
        trackers[name] = tracker
        if let rate = tracker.learnedRate, Defaults[.deviceDrainRates][name] != rate {
            Defaults[.deviceDrainRates][name] = rate
        }
        return alert
    }

    private func disconnected(_ device: AudioOutputDevice) {
        batteryTasks.removeValue(forKey: device.name)?.cancel()
        trackers.removeValue(forKey: device.name)
        guard shouldShow(name: device.name, event: "disconnected") else { return }
        // The list changes before macOS has moved the default output, so
        // reading it now still names the device that just left ("sound moved
        // to AirPods" on an AirPods disconnect). Give it a moment, re-read,
        // and never report the departed device as where the sound went.
        let name = device.name
        let symbol = device.iconName
        disconnectTasks[name]?.cancel()
        disconnectTasks[name] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self else { return }
            await withCheckedContinuation { continuation in
                self.routes.refreshDevices { continuation.resume() }
            }
            guard !Task.isCancelled else { return }
            self.disconnectTasks.removeValue(forKey: name)
            let fallback = self.routes.activeDevice.map(\.name).flatMap { $0 == name ? nil : $0 }
            self.submit(DeviceBanner(
                event: .disconnected, name: name, symbol: symbol,
                fallbackOutput: fallback, battery: .init()
            ), id: Self.bannerID(name))
        }
    }

    // MARK: Battery alerts

    private func pollBatteries() async {
        guard Defaults[.deviceBanners], Defaults[.deviceLowBattery], let known else { return }
        for (name, device) in known where Self.isBluetooth(device) {
            guard let levels = await XPCHelperClient.shared.bluetoothBattery(forDeviceNamed: name), !levels.isEmpty else { continue }
            let alert = evaluate(levels, for: name)
            guard let alert else { continue }
            var minutesLeft: Int?
            var event = DeviceBanner.Event.lowBattery
            var parts: [String] = []
            switch alert {
            case .low(_, let estimate): minutesLeft = estimate
            case .charged(let charged): event = .charged; parts = charged
            }
            let banner = DeviceBanner(
                event: event, name: name, symbol: device.iconName,
                fallbackOutput: nil,
                battery: .init(left: levels["left"], right: levels["right"], caseLevel: levels["case"], main: levels["main"]),
                minutesLeft: minutesLeft, chargedParts: parts
            )
            submit(banner, id: Self.bannerID(name) + ":battery")
        }
    }

    /// Drops repeats of the same event inside a few seconds (flapping links).
    private func shouldShow(name: String, event: String) -> Bool {
        let key = "\(name)|\(event)"
        if let last = lastShown[key], Date().timeIntervalSince(last) < 6 { return false }
        lastShown[key] = Date()
        return true
    }

    private func submit(_ device: DeviceBanner, id: String, updateOnly: Bool = false, duration: TimeInterval? = nil) {
        // A late battery reading must refresh a banner that is still around,
        // never bring a finished one back.
        if updateOnly, !center.contains(id: id) { return }
        let hasBattery = !device.battery.isEmpty
        center.submit(NotchBanner(
            id: id,
            content: .device(device),
            priority: device.event == .disconnected ? .low : .normal,
            duration: duration ?? (device.event == .disconnected ? 3.5 : (hasBattery ? 5 : 4)),
            requeueIfPreempted: false
        ))
    }
}
