//
//  DeviceOutputMenu.swift
//  boringNotch
//
//  The menu that opens when a device banner is tapped: every audio output,
//  the active one ticked, one click to switch.
//

import AppKit

@MainActor
enum DeviceOutputMenu {
    private final class Item: NSMenuItem {
        var handler: (() -> Void)?
        @objc func fire() { handler?() }
    }

    /// `device` is the banner's device; Apple ones get a "Find in Find My" shortcut.
    static func show(for device: DeviceBanner? = nil) {
        let routes = AudioRouteManager.shared
        let menu = NSMenu(title: String(localized: "Sound Output"))
        for device in routes.devices {
            let item = Item(title: device.name, action: #selector(Item.fire), keyEquivalent: "")
            item.target = item
            item.state = device.id == routes.activeDeviceID ? .on : .off
            item.image = NSImage(systemSymbolName: device.iconName, accessibilityDescription: nil)
            item.handler = { routes.select(device) }
            menu.addItem(item)
        }
        if let device, FindMy.canLocate(device.name) {
            menu.addItem(.separator())
            let find = Item(title: String(localized: "Find “\(device.name)” in Find My…"), action: #selector(Item.fire), keyEquivalent: "")
            find.target = find
            find.image = NSImage(systemSymbolName: "location.magnifyingglass", accessibilityDescription: nil)
            find.handler = { FindMy.open() }
            menu.addItem(find)
        }
        guard !menu.items.isEmpty else { return }
        // The notch window doesn't take key focus; the menu still tracks the mouse.
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

/// Shortcut to the Find My app. macOS has no public way to make AirPods ring or to read their
/// last location from another app, so this opens Find My, where the Devices list has "Play Sound".
@MainActor
enum FindMy {
    static func canLocate(_ deviceName: String) -> Bool {
        let name = deviceName.lowercased()
        return ["airpods", "beats", "iphone", "ipad", "macbook", "apple watch"].contains { name.contains($0) }
    }

    static func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.findmy") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// A short sound that fits the device: bright for headphones, soft for speakers.
@MainActor
enum DeviceChime {
    static func soundName(for device: DeviceBanner) -> String {
        switch device.event {
        case .disconnected: "Bottle"
        case .lowBattery: "Basso"
        case .charged: "Hero"
        case .connected:
            switch device.symbol {
            case "hifispeaker", "homepod", "airplayaudio": "Ping"
            case "display", "tv": "Tink"
            default: "Glass"
            }
        }
    }

    static func play(for device: DeviceBanner) {
        guard let sound = NSSound(named: soundName(for: device)) else { return }
        sound.volume = 0.4
        sound.play()
    }
}
