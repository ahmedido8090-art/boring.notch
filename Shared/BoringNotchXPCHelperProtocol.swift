//
//  BoringNotchXPCHelperProtocol.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Foundation

enum BoringNotchAppBundleNames {
    static let legacy = "boringNotch.app"
    static let current = "Boring Notch.app"
}

@objc protocol BoringNotchXPCHelperLunarListener {
    func lunarEventDidUpdate(_ event: BNLunarBrightnessEvent)
    func lunarStreamDidStop(_ reason: String?)
}

@objc(BNLunarBrightnessEvent)
final class BNLunarBrightnessEvent: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }

    let brightness: Double
    let display: Int

    init(brightness: Double, display: Int) {
        self.brightness = brightness
        self.display = display
        super.init()
    }

    required init?(coder: NSCoder) {
        brightness = coder.decodeDouble(forKey: "brightness")
        display = coder.decodeInteger(forKey: "display")
        super.init()
    }

    func encode(with coder: NSCoder) {
        coder.encode(brightness, forKey: "brightness")
        coder.encode(display, forKey: "display")
    }
}

@objc protocol BoringNotchXPCHelperProtocol {
    func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void)
    func migrateLegacyAppBundle(from sourcePath: String, to destinationPath: String, with reply: @escaping (Bool) -> Void)
    func requestAccessibilityAuthorization()
    func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void)
    func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void)
    func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void)
    func displayIDForBrightness(with reply: @escaping (NSNumber?) -> Void)
    func currentScreenBrightness(with reply: @escaping (NSNumber?) -> Void)
    func setScreenBrightness(_ value: Float, with reply: @escaping (Bool) -> Void)
    func adjustScreenBrightness(by value: Float, with reply: @escaping (NSNumber?) -> Void)
    func isLunarAvailable(with reply: @escaping (Bool) -> Void)
    func startLunarEventStream(with reply: @escaping (Bool) -> Void)
    func stopLunarEventStream()
    func setLunarOSDHidden(_ hide: Bool, with reply: @escaping (Bool) -> Void)
    func startNotificationWatching(with reply: @escaping (Bool) -> Void)
    func stopNotificationWatching()
    /// True while this connection owns a running watcher, i.e. banners the
    /// helper hides are guaranteed a live route back to the app.
    func notificationWatcherActive(with reply: @escaping (Bool) -> Void)
    /// The app's verdict on a mirrored banner. Without one the helper puts
    /// the native banner back; `shown == false` does so immediately.
    func acknowledgeNotification(_ token: String, shown: Bool)
    /// Hide macOS' own "AirPods Connected" pill (the notch shows its own
    /// device banner instead). Idempotent; the app re-sends it periodically.
    func setSmartRoutingBannerSuppressed(_ suppressed: Bool)
    func setNotificationFilter(_ bundleIDs: [String], allApps: Bool)
    /// nil when macOS' Focus database can't be read (no Full Disk Access).
    func focusModeActive(with reply: @escaping (NSNumber?) -> Void)
    /// `tmutil status`, boiled down: ["running": 0/1, "percent": 0…1 or -1 when unknown].
    func timeMachineStatus(with reply: @escaping ([String: NSNumber]?) -> Void)
    /// Quits macOS's own volume overlay (OSDUIHelper) so only the notch one shows. launchd restarts it on demand.
    func dismissNativeVolumeOSD()
    /// Moves macOS's AirPods/device volume bubble (a MenuBarAgent window) off-screen for as long as it lasts.
    func hideSystemVolumeBubble()
    /// Battery levels (0–100) of a connected Bluetooth device, keyed
    /// "left", "right", "case" or "main". Empty when the device reports none;
    /// nil when it isn't connected or the lookup failed.
    func bluetoothBattery(forDeviceNamed name: String, with reply: @escaping ([String: NSNumber]?) -> Void)
    /// Turns Low Power Mode on or off (macOS asks for an administrator). Reply: (done, AppleScript error number or 0, message).
    func setLowPowerMode(_ enabled: Bool, prompt: String, with reply: @escaping (Bool, Int, String?) -> Void)
    /// One of `WatchKeyAction`'s raw values: a slide key, lock the screen, or sleep the display. Reply: done.
    func performWatchAction(_ action: String, with reply: @escaping (Bool) -> Void)
    /// One of "sleep", "restart", "shutdown", "lock": a power command from the paired PC. Reply: done.
    func performPCPower(_ action: String, with reply: @escaping (Bool) -> Void)
    /// Posts mouse and keyboard events that came from the paired PC: JSON for an array of `RemoteInput.HelperEvent`. Reply: done.
    func postRemoteInput(_ events: Data, with reply: @escaping (Bool) -> Void)
    /// Sends an iMessage through the Messages app. Reply: (sent, error message).
    func sendMessage(_ text: String, to recipient: String, with reply: @escaping (Bool, String?) -> Void)
}

@objc protocol BoringNotchXPCHelperDelegate {
    func notificationDidAppear(_ payload: [String: String])
}

@objc protocol BoringNotchXPCAppDelegate: BoringNotchXPCHelperLunarListener, BoringNotchXPCHelperDelegate {}
