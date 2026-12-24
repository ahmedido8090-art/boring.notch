//
//  BoringNotchXPCHelper.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import AppKit
import ApplicationServices
import IOKit
import os

class BoringNotchXPCHelper: NSObject, BoringNotchXPCHelperProtocol {
    private weak var connection: NSXPCConnection?

    private let lunarStateQueue = DispatchQueue(label: "BoringNotchXPCHelper.lunar.state")
    private let lunarExecutableURL = URL(fileURLWithPath: "/Applications/Lunar.app/Contents/MacOS/Lunar")
    private var lunarProcess: Process?
    private var lunarPipeHandler: JSONLinesPipeHandler?
    private var lunarStreamTask: Task<Void, Never>?
    private var lunarListener: BoringNotchXPCHelperLunarListener?

    init(connection: NSXPCConnection) {
        self.connection = connection
        super.init()
        // The watcher hides native banners and forwards them over *this*
        // connection. If the app side goes away the callbacks would vanish
        // into a dead proxy while banners stayed hidden, so give the banners
        // back to macOS the moment the connection drops.
        let lost: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                if let self, Self.smartRoutingOwner == ObjectIdentifier(self) {
                    Self.smartRoutingOwner = nil
                    Self.smartRoutingSuppressor.setEnabled(false)
                }
                guard let self, Self.watcherOwner == ObjectIdentifier(self) else { return }
                NSLog("[boringNotch] app connection lost — releasing notification banners")
                Self.watcherOwner = nil
                Self.watcher.onBanner = nil
                Self.watcher.stop()
            }
        }
        connection.interruptionHandler = lost
        connection.invalidationHandler = lost
    }

    override init() {
        super.init()
    }

    deinit {
        var processToTerminate: Process?
        var taskToCancel: Task<Void, Never>?
        var pipeHandlerToClose: JSONLinesPipeHandler?

        lunarStateQueue.sync {
            processToTerminate = self.lunarProcess
            self.lunarProcess = nil

            taskToCancel = self.lunarStreamTask
            self.lunarStreamTask = nil

            pipeHandlerToClose = self.lunarPipeHandler
            self.lunarPipeHandler = nil

            self.lunarListener = nil
        }

        taskToCancel?.cancel()
        if let p = processToTerminate, p.isRunning { p.terminate() }
        if let ph = pipeHandlerToClose {
            Task { await ph.close() }
        }
    }

    @objc func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void) {
        reply(AXIsProcessTrusted())
    }

    @objc func migrateLegacyAppBundle(
        from sourcePath: String,
        to destinationPath: String,
        with reply: @escaping (Bool) -> Void
    ) {
        let sourceURL = URL(fileURLWithPath: sourcePath).standardizedFileURL
        let destinationURL = URL(fileURLWithPath: destinationPath).standardizedFileURL
        let fileManager = FileManager.default

        guard sourceURL.lastPathComponent == BoringNotchAppBundleNames.legacy,
              destinationURL.lastPathComponent == BoringNotchAppBundleNames.current,
              sourceURL.deletingLastPathComponent() == destinationURL.deletingLastPathComponent(),
              fileManager.fileExists(atPath: sourceURL.path),
              !fileManager.fileExists(atPath: destinationURL.path)
        else {
            NSLog("[boringNotch] refused legacy bundle migration for %@ -> %@", sourcePath, destinationPath)
            reply(false)
            return
        }

        do {
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
            NSWorkspace.shared.noteFileSystemChanged(destinationURL.deletingLastPathComponent().path)
            reply(true)
        } catch {
            NSLog("[boringNotch] legacy bundle migration failed for %@: %@", sourcePath, error.localizedDescription)
            reply(false)
        }
    }

    @objc func requestAccessibilityAuthorization() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    @objc func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void) {
        if AXIsProcessTrusted() {
            reply(true)
            return
        }

        guard promptIfNeeded else {
            reply(false)
            return
        }

        requestAccessibilityAuthorization()

        let deadline = DispatchTime.now() + .seconds(15)
        func waitForAuthorization() {
            if AXIsProcessTrusted() {
                reply(true)
            } else if DispatchTime.now() >= deadline {
                reply(false)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    waitForAuthorization()
                }
            }
        }
        waitForAuthorization()
    }

    // MARK: - Notification Center banners

    private static let watcher = NotificationWatcher()
    /// The helper instance (one per connection) whose proxy receives banners.
    private static var watcherOwner: ObjectIdentifier?
    private static let smartRoutingSuppressor = SmartRoutingBannerSuppressor()
    private static var smartRoutingOwner: ObjectIdentifier?

    @objc func startNotificationWatching(with reply: @escaping (Bool) -> Void) {
        // Capture the delegate for this connection before hopping queues —
        // NSXPCConnection.current() is only valid inside the incoming call.
        //
        // Cast to BoringNotchXPCAppDelegate, not its parent protocol: the
        // proxy's conformance is built from the exact interface the
        // connection was configured with, so casting to the parent can
        // return nil and silently swallow every callback.
        let connection = NSXPCConnection.current()
        let proxy = connection?.remoteObjectProxyWithErrorHandler { error in
            NSLog("[boringNotch] notification callback failed: \(error.localizedDescription)")
        }
        let delegate = proxy as? BoringNotchXPCAppDelegate

        if delegate == nil {
            NSLog("[boringNotch] could not obtain notification delegate proxy — banners will not reach the app")
        }

        DispatchQueue.main.async {
            let watcher = Self.watcher
            Self.watcherOwner = ObjectIdentifier(self)
            watcher.onBanner = { notification in
                delegate?.notificationDidAppear([
                    "token": notification.token,
                    "appName": notification.appName ?? "",
                    "bundleID": notification.bundleID ?? "",
                    "title": notification.title ?? "",
                    "subtitle": notification.subtitle ?? "",
                    "body": notification.body ?? ""
                ])
            }
            let started = watcher.start()
            NSLog("[boringNotch] notification watcher start -> \(started), AX trusted: \(AXIsProcessTrusted())")
            reply(started)
        }
    }

    @objc func stopNotificationWatching() {
        DispatchQueue.main.async {
            Self.watcherOwner = nil
            Self.watcher.onBanner = nil
            Self.watcher.stop()
        }
    }

    @objc func setSmartRoutingBannerSuppressed(_ suppressed: Bool) {
        DispatchQueue.main.async {
            Self.smartRoutingOwner = suppressed ? ObjectIdentifier(self) : nil
            Self.smartRoutingSuppressor.setEnabled(suppressed)
        }
    }

    @objc func acknowledgeNotification(_ token: String, shown: Bool) {
        DispatchQueue.main.async { Self.watcher.acknowledge(token: token, shown: shown) }
    }

    @objc func notificationWatcherActive(with reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            reply(Self.watcherOwner == ObjectIdentifier(self) && Self.watcher.isWanted)
        }
    }

    @objc func focusModeActive(with reply: @escaping (NSNumber?) -> Void) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]] else {
            reply(nil)
            return
        }
        // A Focus is on while any store holds an assertion record.
        let active = entries.contains { ($0["storeAssertionRecords"] as? [Any])?.isEmpty == false }
        reply(NSNumber(value: active))
    }

    @objc func hideSystemVolumeBubble() {
        let trusted = AXIsProcessTrusted()
        Self.bubbleLog.notice("hide requested, trusted: \(trusted, privacy: .public)")
        guard trusted else { return }
        DispatchQueue.global(qos: .userInteractive).async {
            // The bubble shows up a beat after the change, so look for it for ~1.5 s, then keep it
            // parked until it disappears on its own (~5 s). The menu bar window itself and the
            // menu-extra dropdowns are left alone: only a window with the volume Lower/Higher buttons counts.
            let start = Date()
            var lastSeen: Date?
            while Date().timeIntervalSince(start) < 9 {
                if Self.moveVolumeBubbleOffscreen() {
                    if lastSeen == nil { Self.bubbleLog.notice("moved the bubble") }
                    lastSeen = Date()
                } else if let lastSeen {
                    if Date().timeIntervalSince(lastSeen) > 0.3 { break }   // it went away by itself
                } else if Date().timeIntervalSince(start) > 1.5 {
                    break                                                    // never appeared
                }
                Thread.sleep(forTimeInterval: 0.03)
            }
        }
    }

    private static let bubbleLog = Logger(subsystem: "theboringteam.boringnotch.helper", category: "bubble")

    /// Returns true if a volume bubble window was found (and moved).
    private static func menuBarAgentPID() -> pid_t? {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "MenuBarAgent" || $0.bundleIdentifier == "com.apple.menuBarAgent" }) {
            return app.processIdentifier
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-x", "MenuBarAgent"]
        let pipe = Pipe()
        task.standardOutput = pipe
        guard (try? task.run()) != nil else { return nil }
        task.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.split(separator: "\n").first.flatMap { pid_t($0) }
    }

    private static var loggedNoAgent = false

    private static func moveVolumeBubbleOffscreen() -> Bool {
        guard let pid = menuBarAgentPID() else {
            if !loggedNoAgent { loggedNoAgent = true; bubbleLog.notice("MenuBarAgent process not found") }
            return false
        }
        let app = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef)
        guard status == .success, let windows = windowsRef as? [AXUIElement] else {
            bubbleLog.notice("AX windows failed: \(status.rawValue, privacy: .public)")
            return false
        }
        for element in windows where containsVolumeButtons(element, depth: 0) {
            var posRef: CFTypeRef?
            var pos = CGPoint.zero
            if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
               let posRef, AXValueGetValue(posRef as! AXValue, .cgPoint, &pos), pos.x < -1000 {
                return true   // already parked
            }
            var target = CGPoint(x: -5000, y: -5000)
            if let value = AXValueCreate(.cgPoint, &target) {
                let result = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
                bubbleLog.notice("moved bubble, result \(result.rawValue, privacy: .public)")
            }
            return true
        }
        return false
    }

    private static func containsVolumeButtons(_ element: AXUIElement, depth: Int) -> Bool {
        for attribute in [kAXTitleAttribute, kAXDescriptionAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
               let text = ref as? String, text == "Volume Lower" || text == "Volume Higher" { return true }
        }
        guard depth < 5 else { return false }
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return false }
        return children.contains { containsVolumeButtons($0, depth: depth + 1) }
    }

    @objc func dismissNativeVolumeOSD() {
        DispatchQueue.global(qos: .userInteractive).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            process.arguments = ["OSDUIHelper"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }

    @objc func timeMachineStatus(with reply: @escaping ([String: NSNumber]?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
            process.arguments = ["status"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return reply(nil) }
            let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: watchdog)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.cancel()
            let text = String(decoding: data, as: UTF8.self)
            func value(_ key: String) -> Double? {
                guard let range = text.range(of: #"\b\#(key) = "?(-?[0-9.]+)"?;"#, options: .regularExpression) else { return nil }
                let digits = text[range].filter { "-.0123456789".contains($0) }
                return Double(digits)
            }
            guard let running = value("Running") else { return reply(nil) }
            reply(["running": NSNumber(value: running), "percent": NSNumber(value: value("Percent") ?? -1)])
        }
    }

    @objc func setLowPowerMode(_ enabled: Bool, prompt: String, with reply: @escaping (Bool, Int, String?) -> Void) {
        Self.runAppleScript(HelperScripts.lowPowerMode(enable: enabled, prompt: prompt)) { ok, number, message in reply(ok, number, message) }
    }

    @objc func performWatchAction(_ action: String, with reply: @escaping (Bool) -> Void) {
        guard let action = WatchKeyAction(rawValue: action) else { return reply(false) }
        if action == .sleepDisplay {
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                process.arguments = ["displaysleepnow"]
                do { try process.run(); process.waitUntilExit(); reply(process.terminationStatus == 0) } catch { reply(false) }
            }
            return
        }
        // Posting key events needs Accessibility; without it nothing happens, so say so.
        guard AXIsProcessTrusted(), let code = action.keyCode, let source = CGEventSource(stateID: .hidSystemState) else { return reply(false) }
        let flags: CGEventFlags = action.usesControlAndCommand ? [.maskControl, .maskCommand] : []
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
        reply(true)
    }

    @objc func performPCPower(_ action: String, with reply: @escaping (Bool) -> Void) {
        switch action {
        case "sleep":
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
                process.arguments = ["sleepnow"]
                do { try process.run(); process.waitUntilExit(); reply(process.terminationStatus == 0) } catch { reply(false) }
            }
        case "restart":
            Self.runAppleScript("tell application \"System Events\" to restart") { ok, _, _ in reply(ok) }
        case "shutdown":
            Self.runAppleScript("tell application \"System Events\" to shut down") { ok, _, _ in reply(ok) }
        case "lock":
            performWatchAction(WatchKeyAction.lockScreen.rawValue, with: reply)
        default:
            reply(false)
        }
    }

    private var remoteButtonsDown = Set<Int>()

    @objc func postRemoteInput(_ events: Data, with reply: @escaping (Bool) -> Void) {
        // Posting events needs Accessibility. At most a modest batch is accepted, and only the known kinds are acted on.
        guard AXIsProcessTrusted(), events.count < 64 * 1024,
              let list = try? JSONDecoder().decode([RemoteInput.HelperEvent].self, from: events), list.count <= 400,
              let source = CGEventSource(stateID: .hidSystemState) else { return reply(false) }
        let bounds = CGDisplayBounds(CGMainDisplayID())
        func point(_ e: RemoteInput.HelperEvent) -> CGPoint? {
            guard let x = e.x, let y = e.y else { return nil }
            return CGPoint(x: bounds.minX + min(1, max(0, x)) * (bounds.width - 1), y: bounds.minY + min(1, max(0, y)) * (bounds.height - 1))
        }
        for event in list {
            switch event.k {
            case "m":
                guard let p = point(event) else { continue }
                let held = remoteButtonsDown.first
                let type: CGEventType = held == nil ? .mouseMoved : (held == 0 ? .leftMouseDragged : (held == 1 ? .rightMouseDragged : .otherMouseDragged))
                let button: CGMouseButton = held == 1 ? .right : (held == 2 ? .center : .left)
                CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap)
            case "b":
                guard let b = event.b, (0...2).contains(b), let down = event.d else { continue }
                let p = point(event) ?? CGEvent(source: nil)?.location ?? .zero
                let types: [(CGEventType, CGEventType)] = [(.leftMouseDown, .leftMouseUp), (.rightMouseDown, .rightMouseUp), (.otherMouseDown, .otherMouseUp)]
                if !down && !remoteButtonsDown.contains(b) && event.x == nil { continue }
                if down { remoteButtonsDown.insert(b) } else { remoteButtonsDown.remove(b) }
                let button: CGMouseButton = b == 1 ? .right : (b == 2 ? .center : .left)
                let created = CGEvent(mouseEventSource: source, mouseType: down ? types[b].0 : types[b].1, mouseCursorPosition: p, mouseButton: button)
                created?.setIntegerValueField(.mouseEventClickState, value: 1)
                created?.post(tap: .cghidEventTap)
            case "s":
                guard let dx = event.dx, let dy = event.dy else { continue }
                CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)?.post(tap: .cghidEventTap)
            case "k":
                guard let code = event.c, let down = event.d, (0...127).contains(code) else { continue }
                let created = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
                created?.flags = CGEventFlags(rawValue: event.f ?? 0)
                created?.post(tap: .cghidEventTap)
            default:
                continue
            }
        }
        reply(true)
    }

    @objc func sendMessage(_ text: String, to recipient: String, with reply: @escaping (Bool, String?) -> Void) {
        guard HelperScripts.isValidRecipient(recipient), !text.isEmpty, text.count <= 4000 else { return reply(false, "Invalid message or recipient") }
        Self.runAppleScript(HelperScripts.sendMessage(text, to: recipient)) { ok, _, message in reply(ok, message) }
    }

    /// NSAppleScript wants the main thread.
    private static func runAppleScript(_ source: String, completion: @escaping (Bool, Int, String?) -> Void) {
        DispatchQueue.main.async {
            var error: NSDictionary?
            _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error {
                completion(false, (error[NSAppleScript.errorNumber] as? Int) ?? 1, error[NSAppleScript.errorMessage] as? String)
            } else {
                completion(true, 0, nil)
            }
        }
    }

    @objc func bluetoothBattery(forDeviceNamed name: String, with reply: @escaping ([String: NSNumber]?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            reply(Self.readBluetoothBattery(deviceNamed: name))
        }
    }

    private static func readBluetoothBattery(deviceNamed name: String) -> [String: NSNumber]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // The profiler is CPU-heavy; keep it from competing with the notch's
        // animation, which is on screen at the same moment.
        process.qualityOfService = .background
        do { try process.run() } catch { return nil }

        // Don't let a stuck profiler hold the connection forever.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }

        func normalized(_ value: String) -> String {
            value.unicodeScalars
                .filter { CharacterSet.alphanumerics.contains($0) }
                .map { Character($0) }
                .reduce(into: "") { $0.append($1) }
                .lowercased()
        }
        let target = normalized(name)
        func percent(_ value: Any?) -> NSNumber? {
            if let number = value as? NSNumber { return number }
            guard let text = value as? String else { return nil }
            let digits = text.filter(\.isNumber)
            return Int(digits).map { NSNumber(value: $0) }
        }

        for section in sections {
            for entry in section["device_connected"] as? [[String: Any]] ?? [] {
                for (deviceName, rawInfo) in entry where normalized(deviceName) == target {
                    guard let info = rawInfo as? [String: Any] else { continue }
                    var levels: [String: NSNumber] = [:]
                    if let v = percent(info["device_batteryLevelLeft"]) { levels["left"] = v }
                    if let v = percent(info["device_batteryLevelRight"]) { levels["right"] = v }
                    if let v = percent(info["device_batteryLevelCase"]) { levels["case"] = v }
                    if let v = percent(info["device_batteryLevelMain"]) { levels["main"] = v }
                    return levels
                }
            }
        }
        return nil
    }

    @objc func setNotificationFilter(_ bundleIDs: [String], allApps: Bool) {
        DispatchQueue.main.async {
            Self.watcher.configureFilter(bundleIDs: Set(bundleIDs), allApps: allApps)
        }
    }
    private class KeyboardBrightnessClient {
        private static let keyboardID: UInt64 = 1
        private var clientInstance: NSObject?
        private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
        private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

        init() {
            var loaded = false
            let bundlePaths = [
                "/System/Library/PrivateFrameworks/CoreBrightness.framework",
                "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
            ]
            for path in bundlePaths where !loaded {
                if let bundle = Bundle(path: path) {
                    loaded = bundle.load()
                }
            }
            if loaded, let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
                clientInstance = cls.init()
            }
        }

        func currentBrightness() -> Float? {
            guard let clientInstance,
                  let fn: BrightnessGetter = methodIMP(on: clientInstance, selector: getSelector, as: BrightnessGetter.self)
            else { return nil }
            return fn(clientInstance, getSelector, Self.keyboardID)
        }

        func setBrightness(_ value: Float) -> Bool {
            guard let clientInstance,
                  let fn: BrightnessSetter = methodIMP(on: clientInstance, selector: setSelector, as: BrightnessSetter.self)
            else { return false }
            return fn(clientInstance, setSelector, value, Self.keyboardID).boolValue
        }

        private typealias BrightnessGetter = @convention(c) (NSObject, Selector, UInt64) -> Float
        private typealias BrightnessSetter = @convention(c) (NSObject, Selector, Float, UInt64) -> ObjCBool

        private func methodIMP<T>(on object: NSObject, selector: Selector, as type: T.Type) -> T? {
            guard let cls = object_getClass(object),
                  let method = class_getInstanceMethod(cls, selector)
            else { return nil }
            let imp = method_getImplementation(method)
            return unsafeBitCast(imp, to: type)
        }
    }

    private static let keyboardClient = KeyboardBrightnessClient()

    @objc func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void) {
        reply(Self.keyboardClient.currentBrightness().map { NSNumber(value: $0) })
    }

    @objc func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.setBrightness(value))
    }
    // MARK: - Screen Brightness (moved from client app into helper)

    private func brightnessDisplayID() -> CGDirectDisplayID {
        let mainDisplayID = CGMainDisplayID()
        var tmp: Float = 0

        if displayServicesGetBrightness(displayID: mainDisplayID, out: &tmp) || ioServiceFor(displayID: mainDisplayID) != nil {
            return mainDisplayID
        }

        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        let allocated = Int(count)
        var ids = [CGDirectDisplayID](repeating: 0, count: allocated)
        CGGetOnlineDisplayList(count, &ids, &count)
        for id in ids {
            if CGDisplayIsBuiltin(id) != 0 {
                return id
            }
        }

        return mainDisplayID
    }

    @objc func currentScreenBrightness(with reply: @escaping (NSNumber?) -> Void) {
        let displayID = brightnessDisplayID()
        var b: Float = 0
        if displayServicesGetBrightness(displayID: displayID, out: &b) {
            reply(NSNumber(value: b))
            return
        }
        if let io = ioServiceFor(displayID: displayID) {
            var level: Float = 0
            if IODisplayGetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, &level) == kIOReturnSuccess {
                IOObjectRelease(io)
                reply(NSNumber(value: level))
                return
            }
            IOObjectRelease(io)
        }
        reply(nil)
    }

    @objc func setScreenBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        let clamped = max(0, min(1, value))
        let displayID = brightnessDisplayID()
        if displayServicesSetBrightness(displayID: displayID, value: clamped) {
            reply(true)
            return
        }
        if let io = ioServiceFor(displayID: displayID) {
            let ok = IODisplaySetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, clamped) == kIOReturnSuccess
            IOObjectRelease(io)
            reply(ok)
            return
        }
        reply(false)
    }

    @objc func adjustScreenBrightness(by value: Float, with reply: @escaping (NSNumber?) -> Void) {
        let displayID = brightnessDisplayID()
        if displayServicesSetBrightnessSmooth(displayID: displayID, value: value) {
            // Read back inside the helper so the client pays for one RPC
            // instead of two (adjust + currentScreenBrightness).
            var b: Float = 0
            if displayServicesGetBrightness(displayID: displayID, out: &b) {
                reply(NSNumber(value: b))
                return
            }
            reply(nil)
            return
        }
        if let io = ioServiceFor(displayID: displayID) {
            var ioCurrent: Float = 0
            if IODisplayGetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, &ioCurrent) == kIOReturnSuccess {
                let target = max(0, min(1, ioCurrent + value))
                let ok = IODisplaySetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, target) == kIOReturnSuccess
                IOObjectRelease(io)
                reply(ok ? NSNumber(value: target) : nil)
                return
            }
            IOObjectRelease(io)
        }
        reply(nil)
    }

    // MARK: - Lunar Events

    @objc func displayIDForBrightness(with reply: @escaping (NSNumber?) -> Void) {
        let id = brightnessDisplayID()
        reply(NSNumber(value: id))
    }

    @objc func isLunarAvailable(with reply: @escaping (Bool) -> Void) {
        reply(FileManager.default.isExecutableFile(atPath: lunarExecutableURL.path))
    }

    @objc func startLunarEventStream(with reply: @escaping (Bool) -> Void) {
        lunarStateQueue.async { [weak self] in
            guard let self else {
                reply(false)
                return
            }

            if let lunarProcess = self.lunarProcess, lunarProcess.isRunning {
                reply(true)
                return
            }

            guard FileManager.default.isExecutableFile(atPath: self.lunarExecutableURL.path) else {
                reply(false)
                return
            }

            guard let connection = self.connection else {
                reply(false)
                return
            }

            let listenerProxy = connection.remoteObjectProxyWithErrorHandler { _ in
                self.stopLunarEventStream()
            } as? BoringNotchXPCHelperLunarListener

            guard let listenerProxy else {
                reply(false)
                return
            }

            let process = Process()
            process.executableURL = self.lunarExecutableURL
            process.arguments = ["@", "listen", "--only-user-adjustments", "-j"]

            let pipeHandler = JSONLinesPipeHandler()
            process.standardOutput = pipeHandler.outputPipe
            process.standardError = FileHandle.nullDevice

            process.terminationHandler = { [weak self] _ in
                self?.stopLunarEventStream(reason: "Lunar stream ended")
            }

            do {
                try process.run()
            } catch {
                reply(false)
                return
            }

            self.lunarProcess = process
            self.lunarPipeHandler = pipeHandler
            self.lunarListener = listenerProxy

            let currentPipeHandler = pipeHandler
            self.lunarStreamTask = Task { [weak self] in
                await self?.readLunarEvents(pipeHandler: currentPipeHandler)
            }

            reply(true)
        }
    }

    @objc func stopLunarEventStream() {
        stopLunarEventStream(reason: nil)
    }

    private func stopLunarEventStream(reason: String?) {
        lunarStateQueue.async { [weak self] in
            guard let self else { return }

            self.lunarStreamTask?.cancel()
            self.lunarStreamTask = nil

            if let lunarProcess = self.lunarProcess, lunarProcess.isRunning {
                lunarProcess.terminate()
            }

            self.lunarProcess = nil

            if let pipeHandler = self.lunarPipeHandler {
                pipeHandler.close()
            }

            self.lunarPipeHandler = nil

            if let reason {
                self.lunarListener?.lunarStreamDidStop(reason)
            }

            self.lunarListener = nil
        }
    }

    private func readLunarEvents(pipeHandler: JSONLinesPipeHandler) async {
        await pipeHandler.readJSONLines(as: LunarBrightnessEvent.self) { [weak self] event in
            self?.emitLunarEvent(event)
        }
    }

    private func emitLunarEvent(_ event: LunarBrightnessEvent) {
        let payload = BNLunarBrightnessEvent(
            brightness: event.brightness,
            display: event.display
        )
        lunarStateQueue.async { [weak self] in
            self?.lunarListener?.lunarEventDidUpdate(payload)
        }
    }

    // MARK: - Lunar OSD preference (hideOSD)

    private static let lunarBundleID = "fyi.lunar.Lunar"
    private static let lunarHideOSDKey = "hideOSD"

    @objc func setLunarOSDHidden(_ hide: Bool, with reply: @escaping (Bool) -> Void) {
        let appID = Self.lunarBundleID as CFString
        let key = Self.lunarHideOSDKey as CFString
        let value = hide as CFBoolean
        NSLog("Hide OSD in Lunar: \(hide)")
        CFPreferencesSetValue(key, value, appID, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let ok = CFPreferencesSynchronize(appID, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        reply(ok)
    }

    // MARK: - Private helpers for DisplayServices / IOKit access
    private func displayServicesGetBrightness(displayID: CGDirectDisplayID, out: inout Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesGetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        var tmp: Float = 0
        let r = fn(displayID, &tmp)
        if r == 0 { out = tmp; return true }
        return false
    }

    private func displayServicesSetBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func displayServicesSetBrightnessSmooth(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightnessSmooth") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func ioServiceFor(displayID: CGDirectDisplayID) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            let info = IODisplayCreateInfoDictionary(service, 0).takeRetainedValue() as NSDictionary
            if let vendorID = info[kDisplayVendorID] as? UInt32,
               let productID = info[kDisplayProductID] as? UInt32,
               vendorID == CGDisplayVendorNumber(displayID),
               productID == CGDisplayModelNumber(displayID) {
                return service
            }
            IOObjectRelease(service)
        }
        return nil
    }

    // MARK: - Helper handle for private framework
    private enum DisplayServicesHandle {
        static let handle: UnsafeMutableRawPointer? = {
            let paths = [
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                "/System/Library/PrivateFrameworks/DisplayServices.framework/Versions/Current/DisplayServices"
            ]
            for p in paths {
                if let h = dlopen(p, RTLD_LAZY) { return h }
            }
            return nil
        }()
    }
}

// MARK: - Lunar Parsing

private struct LunarBrightnessEvent: Decodable, Sendable {
    let brightness: Double
    let display: Int
}
