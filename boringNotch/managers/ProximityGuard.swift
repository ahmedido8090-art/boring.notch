//
//  ProximityGuard.swift
//  boringNotch
//
//  Dims the screen as you walk away from the Mac and brings it back as you return.
//  "Away" is measured with a Bluetooth device you carry, such as AirPods or a headset:
//  the weaker its signal, the dimmer the screen; a device that disconnects counts as far.
//  Touching the keyboard or mouse always brings full brightness back at once.
//
//  This works for devices that stay connected to the Mac over classic Bluetooth. An
//  iPhone or Apple Watch usually does not, and macOS gives apps no public way to
//  measure their distance, so they can't be used here.
//

import AppKit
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

/// Turns a signal reading into how bright the screen should be (a fraction of its normal level). Pure.
enum ProximityDimming {
    /// Smooths the noisy signal so one bad reading can't flicker the screen.
    static func smooth(previous: Double?, reading: Int?) -> Double? {
        guard let reading else { return previous }
        guard let previous else { return Double(reading) }
        return previous + (Double(reading) - previous) * 0.3
    }

    /// 1 = full brightness, `floor` = as dim as it gets. A strong signal is full; a weak one is `floor`, with a
    /// straight ramp between. Disconnected counts as far, but only after `awayAfter` seconds so a reconnect blip is ignored.
    static func factor(smoothedRSSI: Double?, connected: Bool, disconnectedFor: TimeInterval, awayAfter: TimeInterval,
                       weak: Int, strong: Int, floor: Double) -> Double {
        let floor = min(1, max(0.05, floor))
        guard connected else { return disconnectedFor >= awayAfter ? floor : 1 }
        guard let smoothedRSSI, strong > weak else { return 1 }
        let t = min(1, max(0, (smoothedRSSI - Double(weak)) / Double(strong - weak)))
        return floor + (1 - floor) * t
    }
}

/// Moves the real brightness toward `baseline × factor`, remembering what "normal" was so it can be restored. Pure.
struct ProximityBrightness {
    /// The brightness you had before dimming began; nil when not dimmed.
    private(set) var baseline: Double?
    private var lastSet: Double?

    init(baseline: Double? = nil) { self.baseline = baseline }

    /// The brightness to set now, or nil to leave it alone. Dims gently and restores a little faster.
    mutating func next(current: Double, factor: Double, downStep: Double = 0.02, upStep: Double = 0.05) -> Double? {
        // Someone moved the brightness themselves: that is the new normal, so stop managing it.
        if let lastSet, abs(current - lastSet) > 0.04 {
            baseline = nil
            self.lastSet = nil
        }
        if factor >= 0.99 {
            guard let base = baseline else { return nil }
            if current >= base - 0.01 {
                baseline = nil
                lastSet = nil
                return base > current ? base : nil
            }
            let value = min(base, current + upStep)
            lastSet = value
            return value
        }
        if baseline == nil { baseline = current }
        guard let base = baseline, base > 0.06 else { return nil }
        let target = base * factor
        guard abs(current - target) > 0.01 else { return nil }
        let value = current > target ? max(target, current - downStep) : min(target, current + upStep)
        lastSet = value
        return value
    }

    /// What to set to put everything back, if anything.
    mutating func restore() -> Double? {
        defer { baseline = nil; lastSet = nil }
        return baseline
    }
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
    /// How bright the screen should be right now as a fraction of normal (1 = no dimming).
    @Published private(set) var dimFactor: Double = 1

    private var smoothedRSSI: Double?
    private var disconnectedSince: Date?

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
        dimFactor = 1
        smoothedRSSI = nil
        disconnectedSince = nil
    }

    /// Takes the current signal as "close": full brightness at and above it, falling toward the dimmest level over 20 dB.
    func calibrateNear() {
        guard let rssi = smoothedRSSI ?? lastRSSI.map(Double.init) else { return }
        let strong = Int(rssi.rounded()) - 3
        Defaults[.proximityStrongRSSI] = strong
        Defaults[.proximityWeakRSSI] = strong - 20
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

        smoothedRSSI = ProximityDimming.smooth(previous: smoothedRSSI, reading: lastRSSI)
        if connected { disconnectedSince = nil } else if disconnectedSince == nil { disconnectedSince = Date() }
        dimFactor = ProximityDimming.factor(
            smoothedRSSI: smoothedRSSI, connected: connected, disconnectedFor: disconnectedSince.map { Date().timeIntervalSince($0) } ?? 0,
            awayAfter: Defaults[.proximityAwaySeconds], weak: Defaults[.proximityWeakRSSI], strong: Defaults[.proximityStrongRSSI],
            floor: Defaults[.proximityDimLevel])
    }
}

extension Defaults.Keys {
    static let proximityDeviceAddress = Key<String>("proximityDeviceAddress", default: "")
    /// Signal at or below this is the dimmest the screen goes.
    static let proximityWeakRSSI = Key<Int>("proximityWeakRSSI", default: -85)
    /// Signal at or above this keeps full brightness.
    static let proximityStrongRSSI = Key<Int>("proximityStrongRSSI", default: -65)
    /// The dimmest the screen gets, as a fraction of its normal brightness.
    static let proximityDimLevel = Key<Double>("proximityDimLevel", default: 0.25)
    /// Normal brightness while the screen is dimmed (-1 when not), so it can be restored after a crash or quit.
    static let proximityDimBaseline = Key<Double>("proximityDimBaseline", default: -1)
    static let proximityAwaySeconds = Key<Double>("proximityAwaySeconds", default: 20)
}

/// Applies the dimming to the real screen. Only ever lowers brightness while you are away *and* not touching the Mac.
@MainActor
final class ProximityDimController {
    static let shared = ProximityDimController()
    private var timer: Timer?
    private var brightness = ProximityBrightness(baseline: nil)
    private var busy = false

    /// Starts or stops with the feature, and puts brightness back if it was left dimmed by a quit or crash.
    func refresh() {
        let active = FeatureFlag.proximity.isEnabled && !Defaults[.proximityDeviceAddress].isEmpty
        if active, timer == nil {
            let saved = Defaults[.proximityDimBaseline]
            if saved >= 0 { brightness = ProximityBrightness(baseline: saved) }
            timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.tick() }
            }
        } else if !active, timer != nil {
            stop()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        Task { await restoreNow() }
    }

    func restoreNow() async {
        guard let value = brightness.restore() else { return }
        Defaults[.proximityDimBaseline] = -1
        _ = await XPCHelperClient.shared.setScreenBrightness(Float(value))
    }

    private func tick() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        // Using the keyboard or mouse means you are here, whatever the signal says.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let factor = idle < 8 ? 1 : ProximityGuard.shared.dimFactor
        guard let current = await XPCHelperClient.shared.currentScreenBrightness() else { return }
        let before = brightness.baseline
        guard let value = brightness.next(current: Double(current), factor: factor) else {
            if before != nil, brightness.baseline == nil { Defaults[.proximityDimBaseline] = -1 }
            return
        }
        if let baseline = brightness.baseline { Defaults[.proximityDimBaseline] = baseline }
        _ = await XPCHelperClient.shared.setScreenBrightness(Float(value))
    }
}
