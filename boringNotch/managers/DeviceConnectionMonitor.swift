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
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    private init() {}

    func start() {
        guard !started else { return }
        started = true

        routes.$devices
            .sink { [weak self] devices in self?.devicesChanged(devices) }
            .store(in: &cancellables)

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
        guard shouldShow(name: device.name, event: "connected") else { return }
        let base = DeviceBanner(
            event: .connected, name: device.name, symbol: device.iconName,
            fallbackOutput: nil, battery: .init()
        )
        guard Self.isBluetooth(device) else {
            submit(base, id: Self.bannerID(device.name))
            return
        }

        // Battery needs a profiler run; show as soon as the first answer is
        // in, then keep trying (AirPods report their levels a few seconds
        // after connecting) and update the banner in place.
        batteryTasks[device.name]?.cancel()
        batteryTasks[device.name] = Task { [weak self] in
            var banner = base
            for (attempt, delay) in [0.4, 3.0, 5.0].enumerated() {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                let levels = await XPCHelperClient.shared.bluetoothBattery(forDeviceNamed: device.name)
                guard !Task.isCancelled else { return }
                if let levels, !levels.isEmpty {
                    banner.battery = .init(
                        left: levels["left"], right: levels["right"],
                        caseLevel: levels["case"], main: levels["main"]
                    )
                    self.submit(banner, id: Self.bannerID(device.name), updateOnly: attempt > 0)
                    return
                }
                if attempt == 0 { self.submit(banner, id: Self.bannerID(device.name)) }
            }
        }
    }

    private func disconnected(_ device: AudioOutputDevice) {
        batteryTasks.removeValue(forKey: device.name)?.cancel()
        guard shouldShow(name: device.name, event: "disconnected") else { return }
        // The default output has moved on by the time the list changes.
        let fallback = routes.activeDevice.map(\.name)
        submit(DeviceBanner(
            event: .disconnected, name: device.name, symbol: device.iconName,
            fallbackOutput: fallback, battery: .init()
        ), id: Self.bannerID(device.name))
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
            priority: device.event == .connected ? .normal : .low,
            duration: duration ?? (device.event == .connected ? (hasBattery ? 5 : 4) : 3.5),
            requeueIfPreempted: false
        ))
    }
}
