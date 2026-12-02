//
//  NotificationWatcher.swift
//  BoringNotchXPCHelper
//
import AppKit
import ApplicationServices
import Foundation
import os

private let log = Logger(subsystem: "theboringteam.boringnotch.helper", category: "notifications")
private let notificationCenterBundleID = "com.apple.notificationcenterui"
private let orderedChildrenAttribute = "AXOrderedChildren"
private let stackingIdentifierAttribute = "AXStackingIdentifier"
private let maxAccessibilityNodes = 1_024
private let maxTextNodes = 256
private let structuralIdentifiers: Set<String> = [
    "AXNotificationListItems",
    "widgets-overlay-view"
]
/// macOS builds a banner's accessibility tree over several run-loop turns, so
/// one scan right after the window appears can see an empty shell. Re-scan a
/// few times as it fills in.
private let settleDelays: [TimeInterval] = [0.15, 0.4, 0.9]
/// How long a banner may stay text-less before it is mirrored anyway.
private let emptyContentGrace: TimeInterval = 1.5
private let parkedOriginKey = "notificationBannerNativeOrigin"

private extension AXUIElement {
    subscript(attribute: String) -> Any? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    func string(_ attribute: String) -> String? {
        self[attribute] as? String
    }

    func children() -> [AXUIElement] {
        (self[kAXChildrenAttribute] as? [AXUIElement] ?? [])
            + (self[orderedChildrenAttribute] as? [AXUIElement] ?? [])
    }

    func point(_ attribute: String) -> CGPoint? {
        guard let value = self[attribute],
              CFGetTypeID(value as CFTypeRef) == AXValueGetTypeID(),
              AXValueGetType(value as! AXValue) == .cgPoint
        else { return nil }
        var point = CGPoint.zero
        AXValueGetValue(value as! AXValue, .cgPoint, &point)
        return point
    }
}

struct CapturedNotification {
    let token: String
    let appName: String?
    let bundleID: String?
    let title: String?
    let subtitle: String?
    let body: String?
}

final class NotificationWatcher {
    private final class ObserverContext: @unchecked Sendable {
        weak var watcher: NotificationWatcher?
    }

    var onBanner: ((CapturedNotification) -> Void)? 

    private var appElement: AXUIElement?
    private var axObserver: AXObserver?
    private var observerRunLoop: AXObserverRunLoop?
    private var observerContext: ObserverContext?
    private var scanScheduled = false
    private var settleWorkItems: [DispatchWorkItem] = []
    private var observedWindows: [CFHashCode: AXUIElement] = [:]
    /// Banner token → what it last said. The token alone can't tell a new
    /// notification from the previous one when macOS reuses the element.
    private struct LiveBanner {
        var signature: String
        var revision: Int
    }
    private var liveBanners: [String: LiveBanner] = [:]
    private var emptySince: [String: Date] = [:]
    /// Banners deliberately left native (app not allowed), by what they said.
    /// Cleared when the filter changes so they get re-judged.
    private var ignoredBanners: [String: String] = [:]
    /// Banners handed to the app and hidden, waiting for its confirmation.
    /// No confirmation (app hung, dead proxy, dropped message) means the
    /// banner goes back to macOS: the rule is that a notification is never
    /// hidden unless the app has actually taken it.
    private struct PendingAck {
        let base: String
        let signature: String
        let item: DispatchWorkItem
    }
    private var pendingAcks: [String: PendingAck] = [:]
    private let ackTimeout: TimeInterval = 2.0
    private var allowedBundleIDs = Set<String>()
    private var mirrorAllApps = false
    private var parkedWindowByToken: [String: Int] = [:]
    private var parkedWindows: [Int: (window: AXUIElement, origin: CGPoint)] = [:]
    private var bundleIDCache: [String: String] = [:]
    private var wantsRunning = false
    private var attachedPID: pid_t?
    private var healthTimer: DispatchSourceTimer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pendingRestores: [Int: DispatchWorkItem] = [:]
    /// Keep a parked window hidden briefly: macOS reuses the same banner
    /// window, so restoring instantly lets the next banner flash natively.
    private let restoreDelay: TimeInterval = 1.0

    var isRunning: Bool { appElement != nil }
    /// True from `start()` until `stop()`, even while waiting for
    /// Notification Center to (re)launch.
    var isWanted: Bool { wantsRunning }

    func configureFilter(bundleIDs: Set<String>, allApps: Bool) {
        allowedBundleIDs = bundleIDs
        mirrorAllApps = allApps
        ignoredBanners.removeAll()
    }

    @discardableResult
    func start() -> Bool {
        wantsRunning = true
        installHealthMonitoring()
        return attach()
    }

    func stop() {
        wantsRunning = false
        removeHealthMonitoring()
        detach()
    }

    @discardableResult
    private func attach() -> Bool {
        guard AXIsProcessTrusted(), !isRunning,
              let application = NSRunningApplication.runningApplications(
                withBundleIdentifier: notificationCenterBundleID
              ).first else {
            return false
        }

        appElement = AXUIElementCreateApplication(application.processIdentifier)
        guard installObserver(for: application.processIdentifier) else {
            appElement = nil
            return false
        }
        attachedPID = application.processIdentifier

        rescueOrphanedWindows()
        refreshObservedWindows()
        scan()
        return true
    }

    private func detach() {
        settleWorkItems.forEach { $0.cancel() }
        settleWorkItems.removeAll()
        if let observer = axObserver {
            if let appElement {
                removeObserverNotifications(from: appElement, observer: observer)
            }
            for window in observedWindows.values {
                removeObserverNotifications(from: window, observer: observer)
            }
        }
        observedWindows.removeAll()
        observerRunLoop?.stop()
        axObserver = nil
        observerRunLoop = nil
        observerContext = nil
        scanScheduled = false
        liveBanners.removeAll()
        emptySince.removeAll()
        ignoredBanners.removeAll()
        pendingAcks.values.forEach { $0.item.cancel() }
        pendingAcks.removeAll()
        restoreAllWindows()
        appElement = nil
        attachedPID = nil
    }

    // MARK: - Staying attached to Notification Center

    /// notificationcenterui gets relaunched (sleep, Focus changes, crashes).
    /// The AX observer is bound to one pid, so without this the watcher goes
    /// deaf and only the native banner is ever shown.
    private func installHealthMonitoring() {
        guard healthTimer == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == notificationCenterBundleID else { return }
                // Give the new process a moment to build its window tree.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.healthCheck() }
            })
        }
        // A dispatch timer: this process runs under dispatch_main, where
        // RunLoop.main timers are not guaranteed to fire.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.healthCheck() }
        timer.resume()
        healthTimer = timer
    }

    private func removeHealthMonitoring() {
        healthTimer?.cancel()
        healthTimer = nil
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    private func healthCheck() {
        guard wantsRunning else { return }
        let current = NSRunningApplication.runningApplications(
            withBundleIdentifier: notificationCenterBundleID
        ).first { !$0.isTerminated }
        if isRunning, current?.processIdentifier != attachedPID {
            NSLog("[boringNotch] Notification Center restarted — re-attaching")
            detach()
        }
        if !isRunning, current != nil, attach() {
            NSLog("[boringNotch] re-attached to Notification Center (pid \(attachedPID ?? 0))")
        }
        // Safety net: AX events can be dropped or arrive before the banner's
        // contents exist, so never rely on them alone.
        if isRunning { scan() }
    }

    private func addObserverNotifications(to element: AXUIElement) -> Bool {
        guard let observer = axObserver, let context = observerContext else { return false }
        let refcon = Unmanaged.passUnretained(context).toOpaque()
        var registered = false
        for notification in NotificationObservationPolicy.structuralNotifications {
            let result = AXObserverAddNotification(
                observer,
                element,
                notification as CFString,
                refcon
            )
            if result == .success {
                registered = true
            }
        }
        return registered
    }

    private func removeObserverNotifications(from element: AXUIElement, observer: AXObserver) {
        for notification in NotificationObservationPolicy.structuralNotifications {
            AXObserverRemoveNotification(observer, element, notification as CFString)
        }
    }

    private func refreshObservedWindows() {
        guard let appElement else { return }
        let windows = (appElement[kAXWindowsAttribute] as? [AXUIElement]) ?? []
        var current = Set<CFHashCode>()
        for window in windows {
            let subrole = window.string(kAXSubroleAttribute)
            let identifier = window.string(kAXIdentifierAttribute)
            guard NotificationObservationPolicy.shouldObserveElement(
                subrole: subrole,
                identifier: identifier
            ) else { continue }

            let key = CFHash(window)
            current.insert(key)
            if let existing = observedWindows[key], !CFEqual(existing, window) {
                observedWindows.removeValue(forKey: key)
            }
            guard observedWindows[key] == nil else { continue }
            _ = addObserverNotifications(to: window)
            observedWindows[key] = window
        }

        let stale = observedWindows.keys.filter { !current.contains($0) }
        for key in stale {
            if let window = observedWindows.removeValue(forKey: key) {
                if let observer = axObserver {
                    removeObserverNotifications(from: window, observer: observer)
                }
            }
        }
    }

    private func installObserver(for processIdentifier: pid_t) -> Bool {
        var observer: AXObserver?
        let result = AXObserverCreate(processIdentifier, { _, element, notification, refcon in
            guard let refcon else { return }
            let context = Unmanaged<ObserverContext>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            let subrole = name == "AXUIElementDestroyed"
                ? nil
                : element.string(kAXSubroleAttribute)
            let identifier = name == "AXUIElementDestroyed"
                ? nil
                : element.string(kAXIdentifierAttribute)
            DispatchQueue.main.async { [weak context] in
                context?.watcher?.handleObserverEvent(
                    notification: name,
                    subrole: subrole,
                    identifier: identifier
                )
            }
        }, &observer)
        guard result == .success, let observer, let appElement else { return false }

        let context = ObserverContext()
        context.watcher = self
        observerContext = context
        axObserver = observer
        guard addObserverNotifications(to: appElement) else {
            axObserver = nil
            observerContext = nil
            return false
        }

        let runLoop = AXObserverRunLoop(observer: observer)
        guard runLoop.start() else {
            axObserver = nil
            observerContext = nil
            return false
        }
        observerRunLoop = runLoop
        return true
    }

    private func handleObserverEvent(
        notification: String,
        subrole: String?,
        identifier: String?
    ) {
        guard NotificationObservationPolicy.shouldScan(
            notification: notification,
            subrole: subrole,
            identifier: identifier
        ) else { return }

        scheduleScan()
        scheduleSettleScans()
    }

    private func scheduleSettleScans() {
        guard settleWorkItems.isEmpty else { return }
        for delay in settleDelays {
            let item = DispatchWorkItem { [weak self] in self?.scan() }
            settleWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
        let last = (settleDelays.last ?? 0) + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + last) { [weak self] in
            self?.settleWorkItems.removeAll()
        }
    }

    private func scheduleScan() {
        guard !scanScheduled else { return }
        scanScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scanScheduled = false
            self.scan()
        }
    }

    private func scan() {
        autoreleasepool {
            guard let appElement else { return }
            refreshObservedWindows()
            var seen = Set<String>()

            for window in (appElement[kAXWindowsAttribute] as? [AXUIElement]) ?? [] {
                guard case .banners(let banners) = inspect(window) else { continue }

                for banner in banners {
                    let token = token(for: banner)
                    seen.insert(token)

                    if ignoredBanners[token] != nil {
                        // Left native on purpose; only a changed text re-judges it.
                        let signature = Self.signature(of: collectText(in: banner))
                        if signature == ignoredBanners[token] { continue }
                        ignoredBanners.removeValue(forKey: token)
                    }

                    if var live = liveBanners[token] {
                        // Same element — but macOS recycles banner elements,
                        // so a changed text means a brand-new notification.
                        let parts = collectText(in: banner)
                        let signature = Self.signature(of: parts)
                        guard !signature.isEmpty, signature != live.signature else { continue }
                        live.signature = signature
                        live.revision += 1
                        liveBanners[token] = live
                        let notification = captured(banner, token: "\(token)#\(live.revision)", parts: parts)
                        guard mirrorAllApps || isAllowed(notification), park(window, for: token) else { continue }
                        deliver(notification, base: token, signature: signature)
                        continue
                    }

                    // Hide first when every app is mirrored: reading the text
                    // is slow enough for the native banner to be seen.
                    let parkedEarly = mirrorAllApps && park(window, for: token)
                    let parts = collectText(in: banner)
                    let signature = Self.signature(of: parts)

                    // An empty shell: the tree is still being built. Wait for
                    // the next scan rather than mirroring a blank banner.
                    if signature.isEmpty {
                        let since = emptySince[token] ?? Date()
                        emptySince[token] = since
                        if Date().timeIntervalSince(since) < emptyContentGrace {
                            if parkedEarly { restoreWindowIfUnused(token) }
                            continue
                        }
                    }
                    emptySince.removeValue(forKey: token)

                    let notification = captured(banner, token: token, parts: parts)
                    log.notice("banner seen: app=\(notification.appName ?? "?", privacy: .public) bundle=\(notification.bundleID ?? "?", privacy: .public) id=\(token, privacy: .public) subrole=\(banner.string(kAXSubroleAttribute) ?? "?", privacy: .public)")
                    guard mirrorAllApps || isAllowed(notification) else {
                        NSLog("[boringNotch] banner left native, app not allowed: \(notification.appName ?? "?") / \(notification.bundleID ?? "?")")
                        ignoredBanners[token] = signature
                        continue
                    }
                    guard parkedEarly || park(window, for: token) else {
                        NSLog("[boringNotch] could not hide notification banner \(token)")
                        liveBanners[token] = LiveBanner(signature: signature, revision: 0)
                        continue
                    }

                    liveBanners[token] = LiveBanner(signature: signature, revision: 0)
                    deliver(notification, base: token, signature: signature)
                }
            }

            let removed = Set(liveBanners.keys).subtracting(seen)
            for token in removed { liveBanners.removeValue(forKey: token) }
            ignoredBanners = ignoredBanners.filter { seen.contains($0.key) }
            emptySince = emptySince.filter { seen.contains($0.key) }
            removed.forEach(restoreWindowIfUnused)
        }
    }

    /// Sends a banner to the app and arms the fail-open timer.
    private func deliver(_ notification: CapturedNotification, base: String, signature: String) {
        guard let onBanner else {
            log.error("no receiver for banner; leaving it native")
            giveBack(base: base, signature: signature)
            return
        }
        let emitted = notification.token
        pendingAcks[emitted]?.item.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.pendingAcks.removeValue(forKey: emitted) != nil else { return }
            log.error("app did not confirm banner within \(self.ackTimeout, privacy: .public)s; restoring native banner")
            self.giveBack(base: base, signature: signature)
        }
        pendingAcks[emitted] = PendingAck(base: base, signature: signature, item: item)
        DispatchQueue.main.asyncAfter(deadline: .now() + ackTimeout, execute: item)
        log.notice("banner mirrored, app=\(notification.appName ?? "?", privacy: .public)")
        onBanner(notification)
    }

    /// The app's verdict on a banner: `shown == false` returns it to macOS now.
    func acknowledge(token: String, shown: Bool) {
        guard let pending = pendingAcks.removeValue(forKey: token) else { return }
        pending.item.cancel()
        if !shown {
            log.info("app declined banner; restoring native banner")
            giveBack(base: pending.base, signature: pending.signature)
        }
    }

    /// Shows the native banner again and stops re-capturing it.
    private func giveBack(base: String, signature: String) {
        ignoredBanners[base] = signature
        guard let key = parkedWindowByToken.removeValue(forKey: base),
              !parkedWindowByToken.values.contains(key),
              let parked = parkedWindows.removeValue(forKey: key) else { return }
        pendingRestores.removeValue(forKey: key)?.cancel()
        moveWindow(parked.window, to: parked.origin)
    }

    private static func signature(of parts: [String: String]) -> String {
        [parts["title"], parts["subtitle"], parts["body"]]
            .compactMap { $0 }
            .joined(separator: "\u{1F}")
    }

    private enum WindowContents {
        case ignored
        case banners([AXUIElement])
    }

    private func inspect(_ root: AXUIElement) -> WindowContents {
        var pending: [(element: AXUIElement, insideBanner: Bool, insideList: Bool)] = [
            (root, false, false)
        ]
        var visited = Set<CFHashCode>()
        var banners: [AXUIElement] = []

        while let node = pending.popLast() {
            let element = node.element
            guard visited.insert(CFHash(element)).inserted else { continue }
            guard visited.count <= maxAccessibilityNodes else {
                NSLog("[boringNotch] banner left native, AX tree over \(maxAccessibilityNodes) nodes")
                return .ignored
            }

            let subrole = element.string(kAXSubroleAttribute)
            let identifier = element.string(kAXIdentifierAttribute)
            let stackingIdentifier = node.insideList && subrole == "AXButton"
                ? element.string(stackingIdentifierAttribute)
                : nil
            if NotificationPanelDetection.isPanel(
                subrole: subrole,
                identifier: identifier,
                stackingIdentifier: stackingIdentifier,
                insideNotificationList: node.insideList && !node.insideBanner
            ) || NotificationPanelDetection.isDesktopWidget(identifier: identifier) {
                return .ignored
            }

            if !node.insideBanner, NotificationPanelDetection.isBanner(subrole: subrole) {
                banners.append(element)
            }

            let childInsideBanner = node.insideBanner || NotificationPanelDetection.isBanner(subrole: subrole)
            let childInsideList = node.insideList
                || identifier == NotificationPanelDetection.panelListIdentifier
            pending.append(contentsOf: element.children().reversed().map {
                ($0, childInsideBanner, childInsideList)
            })
        }

        return banners.isEmpty ? .ignored : .banners(banners)
    }

    private func token(for banner: AXUIElement) -> String {
        if let identifier = banner.string(kAXIdentifierAttribute),
           !identifier.isEmpty,
           !structuralIdentifiers.contains(identifier) {
            return identifier
        }
        if let stackingIdentifier = banner.string(stackingIdentifierAttribute),
           !stackingIdentifier.isEmpty {
            return stackingIdentifier
        }

        return "ax-\(CFHash(banner))"
    }

    private func park(_ window: AXUIElement, for token: String) -> Bool {
        let key = Int(bitPattern: CFHash(window))
        // A hash can be reused by a successor of a destroyed window.
        if let existing = parkedWindows[key], !CFEqual(existing.window, window) {
            parkedWindows.removeValue(forKey: key)
        }
        if parkedWindows[key] == nil {
            guard let origin = window.point(kAXPositionAttribute) else { return false }
            if origin.x > -9000, origin.y > -9000 {
                UserDefaults.standard.set([Double(origin.x), Double(origin.y)], forKey: parkedOriginKey)
            }
            parkedWindows[key] = (window, origin)
            var hidden = CGPoint(x: -10000, y: -10000)
            guard let value = AXValueCreate(.cgPoint, &hidden),
                  AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
            else {
                parkedWindows.removeValue(forKey: key)
                return false
            }
        }
        pendingRestores.removeValue(forKey: key)?.cancel()
        parkedWindowByToken[token] = key
        return true
    }

    private func restoreWindowIfUnused(_ token: String) {
        guard let key = parkedWindowByToken.removeValue(forKey: token),
              !parkedWindowByToken.values.contains(key),
              parkedWindows[key] != nil
        else { return }
        pendingRestores[key]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRestores.removeValue(forKey: key)
            guard !self.parkedWindowByToken.values.contains(key),
                  let parked = self.parkedWindows.removeValue(forKey: key) else { return }
            self.moveWindow(parked.window, to: parked.origin)
        }
        pendingRestores[key] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay, execute: item)
    }

    private func moveWindow(_ window: AXUIElement, to point: CGPoint) {
        var origin = point
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    /// If the helper died while a banner was parked, that Notification Center
    /// window is still sitting off-screen and every native banner would be
    /// invisible. Put such windows back where they last lived.
    private func rescueOrphanedWindows() {
        guard let appElement,
              let saved = UserDefaults.standard.array(forKey: parkedOriginKey) as? [Double],
              saved.count == 2 else { return }
        for window in (appElement[kAXWindowsAttribute] as? [AXUIElement]) ?? [] {
            guard let position = window.point(kAXPositionAttribute),
                  position.x <= -9000, position.y <= -9000 else { continue }
            NSLog("[boringNotch] restoring orphaned off-screen notification window")
            moveWindow(window, to: CGPoint(x: saved[0], y: saved[1]))
        }
    }

    private func restoreAllWindows() {
        pendingRestores.values.forEach { $0.cancel() }
        pendingRestores.removeAll()
        for parked in parkedWindows.values {
            moveWindow(parked.window, to: parked.origin)
        }
        parkedWindowByToken.removeAll()
        parkedWindows.removeAll()
    }

    private func captured(
        _ banner: AXUIElement,
        token: String,
        parts: [String: String]
    ) -> CapturedNotification {
        let description = (banner["AXAttributedDescription"] as? NSAttributedString)?.string
            ?? banner["AXAttributedDescription"] as? String
        let appName = description.flatMap { value in
            value.split(separator: ",", maxSplits: 1)
                .first
                .map { Self.cleanedAppName(String($0)) }
        }

        return CapturedNotification(
            token: token,
            appName: appName,
            bundleID: appName.flatMap(bundleID(forAppNamed:)),
            title: parts["title"],
            subtitle: parts["subtitle"],
            body: parts["body"]
        )
    }

    private func collectText(in root: AXUIElement) -> [String: String] {
        var parts: [String: String] = [:]
        var pending = [root]
        var visited = Set<CFHashCode>()

        while let element = pending.popLast() {
            guard visited.insert(CFHash(element)).inserted else { continue }
            guard visited.count <= maxTextNodes else { break }

            if let identifier = element.string(kAXIdentifierAttribute),
               let value = element[kAXValueAttribute] as? String {
                let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
                switch identifier {
                case "title":
                    parts["title"] = value
                case "header" where parts["title"] == nil:
                    parts["title"] = value
                case "subtitle":
                    parts["subtitle"] = value
                case "body":
                    parts["body"] = value
                default:
                    break
                }
            }

            pending.append(contentsOf: element.children().reversed())
        }

        return parts
    }

    private func bundleID(forAppNamed name: String) -> String? {
        let target = Self.normalizedAppName(name)
        guard !target.isEmpty else { return nil }
        if let cached = bundleIDCache[target] { return cached }

        let running = NSWorkspace.shared.runningApplications
            .filter {
                guard let localizedName = $0.localizedName else { return false }
                return Self.normalizedAppName(localizedName) == target
            }
            .sorted(by: Self.preferRegularApplication)
            .compactMap { $0.bundleIdentifier }
            .first

        if let resolved = resolveBundleID(
            forRunningBundleID: running,
            appName: name,
            target: target
        ) {
            bundleIDCache[target] = resolved
            return resolved
        }
        return nil
    }

    private func resolveBundleID(
        forRunningBundleID runningBundleID: String?,
        appName: String,
        target: String
    ) -> String? {
        if let runningBundleID {
            return normalizedBundleIdentifier(runningBundleID)
        }

        let displayName = Self.cleanedAppName(appName)
        let withoutSpaces = displayName.replacingOccurrences(of: " ", with: "")
        let filenameCandidates = withoutSpaces == displayName
            ? [displayName]
            : [displayName, withoutSpaces]
        let directories = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications")
        ]

        for directory in directories {
            for candidate in filenameCandidates where !candidate.isEmpty {
                let appURL = directory.appendingPathComponent(candidate).appendingPathExtension("app")
                if let bundleID = bundleIdentifier(at: appURL) {
                    return normalizedBundleIdentifier(bundleID)
                }
            }
        }

        for directory in directories {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]
            ) else { continue }

            for entry in entries where entry.pathExtension == "app" {
                guard let bundle = Bundle(url: entry), let bundleID = bundle.bundleIdentifier else { continue }
                let names = [
                    entry.deletingPathExtension().lastPathComponent,
                    bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                    bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ]
                if names.contains(where: { name in
                    guard let name else { return false }
                    return Self.normalizedAppName(name) == target
                }) {
                    return normalizedBundleIdentifier(bundleID)
                }
            }
        }
        return nil
    }

    private func bundleIdentifier(at appURL: URL) -> String? {
        guard FileManager.default.fileExists(atPath: appURL.path) else { return nil }
        return Bundle(url: appURL)?.bundleIdentifier
    }

    private func normalizedBundleIdentifier(_ bundleID: String) -> String {
        let lower = bundleID.lowercased()
        if lower.hasPrefix("com.apple.safaritechnologypreview.") {
            return "com.apple.SafariTechnologyPreview"
        }
        if lower.hasPrefix("com.apple.webkit.") || lower.hasPrefix("com.apple.safari.") {
            return "com.apple.Safari"
        }
        let components = bundleID.components(separatedBy: ".")
        if let helperIndex = components.firstIndex(where: { $0.lowercased() == "helper" }) {
            return components[0..<helperIndex].joined(separator: ".")
        }
        return bundleID
    }

    private static func normalizedAppName(_ name: String) -> String {
        cleanedAppName(name).lowercased()
    }

    private static func cleanedAppName(_ name: String) -> String {
        name.filter { !$0.unicodeScalars.allSatisfy(bidiControlCharacters.contains) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let bidiControlCharacters: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "\u{200E}\u{200F}")
        set.insert(charactersIn: "\u{2066}"..."\u{2069}")
        set.insert(charactersIn: "\u{202A}"..."\u{202E}")
        return set
    }()

    private static func preferRegularApplication(
        _ lhs: NSRunningApplication,
        _ rhs: NSRunningApplication
    ) -> Bool {
        if lhs.activationPolicy == .regular, rhs.activationPolicy != .regular {
            return true
        }
        if rhs.activationPolicy == .regular, lhs.activationPolicy != .regular {
            return false
        }
        return lhs.processIdentifier < rhs.processIdentifier
    }

    private func isAllowed(_ notification: CapturedNotification) -> Bool {
        if let bundleID = notification.bundleID {
            return allowedBundleIDs.contains(bundleID)
        }
        guard let appName = notification.appName?.lowercased(), !appName.isEmpty else {
            return false
        }
        return allowedBundleIDs.contains { bundleID in
            guard let lastComponent = bundleID.split(separator: ".").last else { return false }
            return Self.normalizedAppName(appName) == Self.normalizedAppName(String(lastComponent))
        }
    }
}

private final class AXObserverRunLoop {
    private let observer: AXObserver
    private let ready = DispatchSemaphore(value: 0)
    private var thread: Thread?
    private var runLoop: CFRunLoop?

    init(observer: AXObserver) {
        self.observer = observer
    }

    func start() -> Bool {
        let thread = Thread { [weak self] in
            guard let self else { return }
            let runLoop = CFRunLoopGetCurrent()
            self.runLoop = runLoop
            CFRunLoopAddSource(
                runLoop,
                AXObserverGetRunLoopSource(self.observer),
                .defaultMode
            )
            self.ready.signal()
            CFRunLoopRun()
            CFRunLoopRemoveSource(
                runLoop,
                AXObserverGetRunLoopSource(self.observer),
                .defaultMode
            )
        }
        self.thread = thread
        thread.start()
        return ready.wait(timeout: .now() + 1) == .success
    }

    func stop() {
        guard let runLoop else { return }
        CFRunLoopStop(runLoop)
        CFRunLoopWakeUp(runLoop)
        thread = nil
        self.runLoop = nil
    }
}

// MARK: - macOS "AirPods Connected" pill

/// macOS announces a newly connected audio device with its own pill, drawn by
/// MenuBarAgent (a window identified `smart-routing-system-banner`). It
/// clashes with the notch's device banner, so while device banners are on
/// this parks that window off-screen and dismisses the pill.
///
/// Same rules as the notification watcher: nothing the pill can't be
/// recognised as, or anything with a button other than "Dismiss" (a prompt
/// the user may need to answer), is ever hidden, and everything is put back
/// when the suppressor is switched off or the app connection is lost.
final class SmartRoutingBannerSuppressor {
    private final class Context: @unchecked Sendable {
        weak var owner: SmartRoutingBannerSuppressor?
    }

    private static let bundleID = "com.apple.MenuBarAgent"
    private static let windowIdentifier = "smart-routing-system-banner"
    private static let dismissIdentifier = "com.apple.controlcenter.dismiss"
    private static let originKey = "smartRoutingBannerNativeOrigin"
    private static let maxNodes = 200

    private var enabled = false
    private var appElement: AXUIElement?
    private var observer: AXObserver?
    private var runLoop: AXObserverRunLoop?
    private var context: Context?
    private var attachedPID: pid_t?
    /// Windows this suppressor moved off-screen. Matched with CFEqual, never
    /// by hash: a destroyed window's hash can be reused by its successor.
    private var parked: [(window: AXUIElement, origin: CGPoint)] = []
    private var timer: DispatchSourceTimer?
    private var burst: [DispatchWorkItem] = []
    private var loggedUntrusted = false
    private var loggedTick = false
    private var lastSummary = ""

    var isEnabled: Bool { enabled }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            // The pill lives for a few seconds; poll fast as a backstop to
            // the AX events so it is never on screen for long.
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
            log.notice("smart-routing pill suppression on")
            tick()
        } else {
            timer?.cancel()
            timer = nil
            detach()
            log.notice("smart-routing pill suppression off")
        }
    }

    private func tick() {
        guard enabled else { return }
        if !loggedTick {
            loggedTick = true
            log.notice("smart-routing suppressor polling")
        }
        let current = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
            .first { !$0.isTerminated }
        if attachedPID != nil, current?.processIdentifier != attachedPID { detach() }
        if attachedPID == nil, let current { attach(to: current) }
        if attachedPID != nil { scan() }
    }

    private func attach(to application: NSRunningApplication) {
        guard AXIsProcessTrusted() else {
            if !loggedUntrusted {
                loggedUntrusted = true
                log.notice("smart-routing suppressor waiting: helper not trusted for Accessibility")
            }
            return
        }
        loggedUntrusted = false
        let pid = application.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        var created: AXObserver?
        let result = AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon else { return }
            let context = Unmanaged<Context>.fromOpaque(refcon).takeUnretainedValue()
            DispatchQueue.main.async { [weak context] in context?.owner?.burstScan() }
        }, &created)
        guard result == .success, let created else { return }

        let context = Context()
        context.owner = self
        self.context = context
        observer = created
        appElement = app
        guard addNotifications(to: app) else {
            observer = nil; appElement = nil; self.context = nil
            return
        }
        let loop = AXObserverRunLoop(observer: created)
        guard loop.start() else {
            observer = nil; appElement = nil; self.context = nil
            return
        }
        runLoop = loop
        attachedPID = pid
        log.notice("smart-routing suppressor attached to MenuBarAgent pid \(pid, privacy: .public)")
        rescueOrphans()
        scan()
    }

    private func detach() {
        burst.forEach { $0.cancel() }
        burst.removeAll()
        if let observer, let appElement { removeNotifications(from: appElement, observer: observer) }
        restoreAll()
        runLoop?.stop()
        runLoop = nil
        observer = nil
        context = nil
        appElement = nil
        attachedPID = nil
    }

    private func addNotifications(to element: AXUIElement) -> Bool {
        guard let observer, let context else { return false }
        let refcon = Unmanaged.passUnretained(context).toOpaque()
        var any = false
        for name in NotificationObservationPolicy.structuralNotifications
        where AXObserverAddNotification(observer, element, name as CFString, refcon) == .success {
            any = true
        }
        return any
    }

    private func removeNotifications(from element: AXUIElement, observer: AXObserver) {
        for name in NotificationObservationPolicy.structuralNotifications {
            AXObserverRemoveNotification(observer, element, name as CFString)
        }
    }

    /// The pill's window can be reused without a creation event, so scan a
    /// few times right after anything structural changes.
    private func burstScan() {
        guard enabled, burst.isEmpty else { return }
        for delay in [0.0, 0.05, 0.15, 0.35] {
            let item = DispatchWorkItem { [weak self] in self?.scan() }
            burst.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.burst.removeAll() }
    }

    private func scan() {
        guard enabled, let appElement else { return }
        let windows = (appElement[kAXWindowsAttribute] as? [AXUIElement]) ?? []

        // Forget windows that no longer exist.
        parked.removeAll { entry in !windows.contains { CFEqual($0, entry.window) } }
        // The window can be reused for another kind of banner (low battery,
        // …). Anything parked that is no longer the device pill comes back.
        for entry in parked where entry.window.string(kAXIdentifierAttribute) != Self.windowIdentifier {
            restore(entry.window)
        }

        let summary = windows.map { w -> String in
            let at = w.point(kAXPositionAttribute).map { "\(Int($0.x)),\(Int($0.y))" } ?? "?"
            return "\(w.string(kAXIdentifierAttribute) ?? "-")@\(at)"
        }.joined(separator: " | ")
        if summary != lastSummary {
            lastSummary = summary
            log.notice("MenuBarAgent windows: \(summary, privacy: .public)")
        }

        for window in windows where window.string(kAXIdentifierAttribute) == Self.windowIdentifier {
            handle(window)
        }
    }

    private static func isOffscreen(_ point: CGPoint?) -> Bool {
        guard let point else { return false }
        return point.x <= -9000 && point.y <= -9000
    }

    private var savedOrigin: CGPoint? {
        guard let saved = UserDefaults.standard.array(forKey: Self.originKey) as? [Double],
              saved.count == 2 else { return nil }
        return CGPoint(x: saved[0], y: saved[1])
    }

    private func move(_ window: AXUIElement, to point: CGPoint) -> AXError {
        var target = point
        guard let value = AXValueCreate(.cgPoint, &target) else { return .failure }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    /// Decides from the window's actual position, not from remembered state,
    /// so a stale or missing record can never leave the pill visible.
    private func handle(_ window: AXUIElement) {
        let contents = inspect(window)
        let position = window.point(kAXPositionAttribute)
        let hidden = Self.isOffscreen(position)

        // A prompt with its own buttons (not just "Dismiss") may need an
        // answer: show it.
        if contents.otherButtons > 0 {
            if hidden {
                log.notice("smart-routing banner has actions; showing it")
                restore(window)
            }
            return
        }

        // The window is identified before its contents are readable, so hide
        // it on sight rather than waiting to see a Dismiss button.
        if !hidden {
            guard let origin = position else {
                log.error("smart-routing pill: could not read its position")
                return
            }
            UserDefaults.standard.set([Double(origin.x), Double(origin.y)], forKey: Self.originKey)
            let result = move(window, to: CGPoint(x: -10000, y: -10000))
            guard result == .success else {
                log.error("smart-routing pill: hiding failed, AXError \(result.rawValue, privacy: .public)")
                return
            }
            parked.removeAll { CFEqual($0.window, window) }
            parked.append((window, origin))
            log.notice("hid macOS device-connected pill")
        } else if !parked.contains(where: { CFEqual($0.window, window) }), let origin = savedOrigin {
            // Already off-screen but not ours on record (helper restarted).
            parked.append((window, origin))
        }
        // Ask macOS to close it too once its button is readable; it is
        // already invisible either way.
        if let dismiss = contents.dismiss {
            AXUIElementPerformAction(dismiss, kAXPressAction as CFString)
        }
    }

    private func inspect(_ root: AXUIElement) -> (dismiss: AXUIElement?, otherButtons: Int) {
        // No visited-set: CFHash collides for the pill's nested unnamed
        // groups and would hide the button. The tree is acyclic, so a depth
        // and node cap is enough.
        var pending: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var dismiss: AXUIElement?
        var others = 0
        var count = 0
        while let (element, depth) = pending.popLast() {
            count += 1
            guard count <= Self.maxNodes else { break }
            if element.string(kAXRoleAttribute) == kAXButtonRole as String {
                if element.string(kAXIdentifierAttribute) == Self.dismissIdentifier {
                    dismiss = element
                } else {
                    others += 1
                }
            }
            guard depth < 8 else { continue }
            let kids = element[kAXChildrenAttribute] as? [AXUIElement] ?? []
            pending.append(contentsOf: kids.map { ($0, depth + 1) })
        }
        return (dismiss, others)
    }

    private func restore(_ window: AXUIElement) {
        let origin = parked.first { CFEqual($0.window, window) }?.origin ?? savedOrigin
        parked.removeAll { CFEqual($0.window, window) }
        guard let origin else { return }
        _ = move(window, to: origin)
    }

    private func restoreAll() {
        for entry in parked { restore(entry.window) }
        parked.removeAll()
    }

    /// If the helper died while the window was parked it is still off-screen.
    private func rescueOrphans() {
        guard let appElement else { return }
        for window in (appElement[kAXWindowsAttribute] as? [AXUIElement]) ?? []
        where window.string(kAXIdentifierAttribute) == Self.windowIdentifier
            && Self.isOffscreen(window.point(kAXPositionAttribute)) {
            restore(window)
        }
    }
}
