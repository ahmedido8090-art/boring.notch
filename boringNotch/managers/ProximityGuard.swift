//
//  ProximityGuard.swift
//  boringNotch
//
//  Hides private things in the notch (clipboard contents, search results, message
//  text) while you are away from the Mac. "Away" means a Bluetooth device you carry,
//  such as AirPods or a headset, has disconnected or gone weak.
//
//  This works for devices that stay connected to the Mac over classic Bluetooth. An
//  iPhone or Apple Watch usually does not, and macOS gives apps no public way to
//  measure their distance, so they can't be used here.
//

import Combine
import Defaults
import Foundation
import IOBluetooth

/// Decides present/away from readings, with a delay each way so a brief dip doesn't flicker. Pure.
struct ProximityTracker {
    enum State: Equatable { case present, away }

    var awayAfter: TimeInterval = 20
    var backAfter: TimeInterval = 3
    var weakBelow: Int = -80
    var strongAbove: Int = -72

    private(set) var state: State = .present
    private var candidate: State?
    private var since: TimeInterval = 0

    /// `rssi` is nil when it can't be read; a disconnected device counts as away.
    mutating func update(connected: Bool, rssi: Int?, now: TimeInterval) -> State {
        let reading: State
        if !connected {
            reading = .away
        } else if let rssi {
            // Between the two thresholds, keep whatever we had: that is the hysteresis.
            reading = rssi <= weakBelow ? .away : (rssi >= strongAbove ? .present : state)
        } else {
            reading = .present
        }
        if reading == state {
            candidate = nil
        } else {
            if candidate != reading { candidate = reading; since = now }
            let needed = reading == .away ? awayAfter : backAfter
            if now - since >= needed { state = reading; candidate = nil }
        }
        return state
    }

    mutating func reset() { state = .present; candidate = nil }
}

struct PairedDevice: Identifiable, Equatable {
    let address: String
    let name: String
    var id: String { address }
}

@MainActor
final class ProximityGuard: ObservableObject {
    static let shared = ProximityGuard()

    @Published private(set) var isAway = false
    @Published private(set) var lastRSSI: Int?
    @Published private(set) var deviceConnected = false

    private var tracker = ProximityTracker()
    private var timer: Timer?

    private var watching = ""

    /// Starts, stops or retargets the watcher to match the settings, without disturbing it if nothing changed.
    func refresh() {
        let wanted = FeatureFlag.proximity.isEnabled ? Defaults[.proximityDeviceAddress] : ""
        guard wanted != watching else { return }
        start()
    }

    func start() {
        stop()
        watching = FeatureFlag.proximity.isEnabled ? Defaults[.proximityDeviceAddress] : ""
        guard !watching.isEmpty else {
            isAway = false
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        tracker.reset()
        isAway = false
    }

    static func pairedDevices() -> [PairedDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).compactMap { device in
            guard let address = device.addressString else { return nil }
            return PairedDevice(address: address, name: device.name ?? address)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func poll() {
        let address = Defaults[.proximityDeviceAddress]
        tracker.weakBelow = Defaults[.proximityWeakRSSI]
        tracker.strongAbove = tracker.weakBelow + 8
        tracker.awayAfter = Defaults[.proximityAwaySeconds]
        let device = IOBluetoothDevice(addressString: address)
        let connected = device?.isConnected() ?? false
        // 127 means "no reading".
        let raw = connected ? Int(device?.rawRSSI() ?? 127) : 127
        lastRSSI = raw == 127 ? nil : raw
        deviceConnected = connected
        let state = tracker.update(connected: connected, rssi: lastRSSI, now: Date().timeIntervalSinceReferenceDate)
        let away = state == .away
        if away != isAway { isAway = away }
    }
}

extension Defaults.Keys {
    static let proximityDeviceAddress = Key<String>("proximityDeviceAddress", default: "")
    static let proximityWeakRSSI = Key<Int>("proximityWeakRSSI", default: -80)
    static let proximityAwaySeconds = Key<Double>("proximityAwaySeconds", default: 20)
}
