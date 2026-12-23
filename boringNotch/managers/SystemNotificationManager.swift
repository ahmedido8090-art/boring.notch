//
//  SystemNotificationManager.swift
//  boringNotch
//
import AppKit
import Combine
import Defaults
import os

private let log = Logger(subsystem: "theboringteam.boringnotch", category: "notifications")

struct SystemNotification: Identifiable, Equatable {
    let id: String
    let appName: String?
    let bundleID: String?
    let title: String?
    let subtitle: String?
    let body: String?
    let receivedAt: Date
}

@MainActor
final class SystemNotificationManager: ObservableObject {
    static let shared = SystemNotificationManager()

    /// Mirrors the banner center's active notification (device banners are not
    /// notifications and never appear here).
    @Published private(set) var activeNotification: SystemNotification?
    @Published private(set) var queuedNotifications: [SystemNotification] = []
    /// nil until the helper has been able to read the Focus state.
    @Published private(set) var isFocused: Bool?
    private var focusTask: Task<Void, Never>?
    /// Whether the helper is currently mirroring banners (for Settings).
    @Published private(set) var watcherRunning = false
    /// False when macOS has withdrawn (or never given) the helper's
    /// Accessibility trust — which also happens silently when the helper's
    /// code signature changes, e.g. after a rebuild or update.
    @Published private(set) var accessibilityGranted = true
    @Published private(set) var lastMirroredAt: Date?
    /// True between `start()` and `stop()`. While set, a supervisor keeps the
    /// helper's watcher alive: the helper can be relaunched (crash, idle
    /// exit, update) and then silently forgets it was ever asked to watch.
    private var wantsWatching = false
    private var supervisorTask: Task<Void, Never>?
    private var isEnsuringWatcher = false
    private var wakeObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    private let center = NotchBannerCenter.shared
    private var notificationObserver: NSObjectProtocol?

    private init() {
        center.$active
            .map { $0?.notification }
            .removeDuplicates()
            .sink { [weak self] in self?.activeNotification = $0 }
            .store(in: &cancellables)
        center.$queue
            .map { $0.compactMap(\.notification) }
            .removeDuplicates()
            .sink { [weak self] in self?.queuedNotifications = $0 }
            .store(in: &cancellables)

        notificationObserver = NotificationCenter.default.addObserver(
            forName: .systemNotificationDidAppear, object: nil, queue: .main
        ) { [weak self] note in
            guard let payload = note.userInfo as? [String: String] else { return }
            Task { @MainActor in self?.add(payload) }
        }
        #if DEBUG
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.boringNotch.debugTestNotification"), object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo as? [String: String] ?? [:]
            Task { @MainActor in
                self?.showTest(app: info["app"], bundleID: info["bundle"], title: info["title"], body: info["body"])
            }
        }
        #endif
    }

    deinit {
        if let notificationObserver {
            NotificationCenter.default.removeObserver(notificationObserver)
        }
    }

    private func startFocusPolling() {
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            while !Task.isCancelled {
                let state = await XPCHelperClient.shared.focusModeActive()
                await MainActor.run {
                    #if DEBUG
                    if self?.isFocused != state { print("[focus] state:", String(describing: state)) }
                    #endif
                    self?.isFocused = state
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    /// Settings "Send test notification" button and the DEBUG shell hook.
    /// Settings "Send test" buttons (and the debug hook) — any of the fields can be overridden.
    func showTest(app: String? = nil, bundleID: String? = nil, title: String? = nil, body: String? = nil) {
        show(SystemNotification(
            id: UUID().uuidString,
            appName: app ?? "Messages",
            bundleID: bundleID ?? "com.apple.MobileSMS",
            title: title ?? "Alex",
            subtitle: nil,
            body: body ?? "Are we still on for the gym at 6? Bring the good shaker 💪",
            receivedAt: Date()
        ))
    }

    func start() async {
        wantsWatching = true
        startFocusPolling()
        startSupervisor()
        await ensureWatching()
    }

    /// Starts the helper's watcher if it isn't running for this connection.
    private func ensureWatching() async {
        guard wantsWatching, !isEnsuringWatcher else { return }
        isEnsuringWatcher = true
        defer { isEnsuringWatcher = false }

        let trusted = await XPCHelperClient.shared.isAccessibilityAuthorized()
        if accessibilityGranted != trusted {
            log.notice("accessibility trust changed: \(trusted, privacy: .public)")
            accessibilityGranted = trusted
        }
        guard trusted else {
            watcherRunning = false
            return
        }
        if await XPCHelperClient.shared.notificationWatcherActive() {
            watcherRunning = true
            return
        }
        guard wantsWatching else { return }
        log.notice("watcher was not running; restarting")
        updateFilter()
        let started = await XPCHelperClient.shared.startNotificationWatching()
        watcherRunning = started
        #if DEBUG
        print("[notifications] (re)started watcher ->", started)
        #endif
    }

    private func startSupervisor() {
        guard supervisorTask == nil else { return }
        supervisorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                await self?.ensureWatching()
            }
        }
        // Notification Center is relaunched around sleep; don't wait for the
        // next tick to be listening again.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                await self?.ensureWatching()
            }
        }
    }

    func stop() {
        wantsWatching = false
        watcherRunning = false
        supervisorTask?.cancel()
        supervisorTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        focusTask?.cancel()
        focusTask = nil
        XPCHelperClient.shared.stopNotificationWatching()
        center.clearNotifications()
    }

    func holdActive() { center.hold() }

    func resumeDismiss(after delay: TimeInterval = 2) { center.release(after: delay) }

    func dismissActive(token: String? = nil) {
        if let token {
            center.dismiss(id: Self.bannerID(for: token))
        } else if activeNotification != nil {
            center.dismissActive()
        }
    }

    func showNextQueued() { center.rotate() }

    nonisolated static func bannerID(for token: String) -> String { "notification:\(token)" }

    func open(_ notification: SystemNotification) async -> Bool {
        let workspace = NSWorkspace.shared

        for bundleID in candidateBundleIDs(for: notification) {
            let running = workspace.runningApplications.first { application in
                guard !application.isTerminated,
                      let applicationBundleID = application.bundleIdentifier else { return false }
                return normalizeBundleIdentifier(applicationBundleID) == bundleID
            }

            if let running {
                if running.activate(options: [.activateAllWindows]) {
                    return true
                }
                if let appURL = running.bundleURL,
                   await launchApplication(at: appURL) {
                    return true
                }
            }

            if let appURL = workspace.urlForApplication(withBundleIdentifier: bundleID),
               await launchApplication(at: appURL) {
                return true
            }
        }

        return false
    }

    private func add(_ payload: [String: String]) {
        guard let token = payload["token"], !token.isEmpty else { return }
        let appName = nonEmpty(payload["appName"])
        var bundleID = nonEmpty(payload["bundleID"]).map {
            normalizeBundleIdentifier($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // The helper only has the banner's display name and can miss when the
        // source is a helper process or is no longer running. Re-resolve here
        // so both the icon and launch action get the real application.
        if bundleID.map(isLaunchable) != true,
           let appName,
           let resolved = BundleIDResolver.shared.bundleID(forAppNamed: appName) {
            let resolved = normalizeBundleIdentifier(resolved)
            bundleID = resolved
        }

        let notification = SystemNotification(
            id: token,
            appName: appName,
            bundleID: bundleID,
            title: nonEmpty(payload["title"]),
            subtitle: nonEmpty(payload["subtitle"]),
            body: nonEmpty(payload["body"]),
            receivedAt: Date()
        )
        // Every path answers the helper. It hides the native banner while it
        // waits, so a banner we can't or won't show must say so and get the
        // native one back; silence is treated as failure and does the same.
        guard isAllowed(notification) else {
            log.notice("declined banner: app filter")
            XPCHelperClient.shared.acknowledgeNotification(token: token, shown: false)
            return
        }
        if isFocused == true, Defaults[.notificationFocusBehavior] == .hide {
            // Deliberately swallowed: Focus asked for quiet.
            XPCHelperClient.shared.acknowledgeNotification(token: token, shown: true)
            return
        }
        guard Self.hasVisibleNotchWindow else {
            log.notice("declined banner: no visible notch window")
            XPCHelperClient.shared.acknowledgeNotification(token: token, shown: false)
            return
        }
        show(notification)
        lastMirroredAt = Date()
        XPCHelperClient.shared.acknowledgeNotification(token: token, shown: true)
    }

    /// A banner is only worth hiding natively if some notch window can show
    /// it (the notch can be hidden on the screen you're using, or the
    /// primary window ordered out).
    private static var hasVisibleNotchWindow: Bool {
        NSApp.windows.contains { $0 is BoringNotchSkyLightWindow && $0.isVisible && $0.alphaValue > 0 }
    }

    private func show(_ notification: SystemNotification) {
        let focusQuiet = isFocused == true && Defaults[.notificationFocusBehavior] == .quiet
        let hidden = focusQuiet
            || Defaults[.notificationHideAllContent]
            || (notification.bundleID.map { Defaults[.notificationHideContentApps].contains($0) } ?? false)
            || (Defaults[.notificationHideWhenMirroring] && DisplayMirroring.isActive)
        var banner = NotchBanner(
            id: Self.bannerID(for: notification.id),
            content: .notification(notification),
            priority: .normal,
            duration: nil,
            requeueIfPreempted: true
        )
        banner.hidden = hidden
        banner.silent = focusQuiet
        center.submit(banner)
        OTPCodeCopier.shared.handle(notification)
    }

    func updateFilter() {
        XPCHelperClient.shared.setNotificationFilter(
            bundleIDs: Defaults[.notificationAllowedApps],
            allApps: Defaults[.notificationsFromAllApps]
        )
    }

    private func isAllowed(_ notification: SystemNotification) -> Bool {
        if Defaults[.notificationsFromAllApps] { return true }
        if let bundleID = notification.bundleID {
            return Defaults[.notificationAllowedApps].contains(bundleID)
        }
        guard let appName = notification.appName.map(BundleIDResolver.normalizedAppName),
              !appName.isEmpty else {
            return false
        }
        return Defaults[.notificationAllowedApps].contains { bundleID in
            guard let lastComponent = bundleID.split(separator: ".").last else { return false }
            return appName == BundleIDResolver.normalizedAppName(String(lastComponent))
        }
    }

    private func candidateBundleIDs(for notification: SystemNotification) -> [String] {
        let resolved: String?
        if let bundleID = notification.bundleID, isLaunchable(bundleID) {
            resolved = nil
        } else {
            resolved = notification.appName.flatMap {
                BundleIDResolver.shared.bundleID(forAppNamed: $0)
            }
        }
        return Self.bundleIDCandidates(for: notification, resolvedBundleID: resolved)
    }

    nonisolated static func bundleIDCandidates(
        for notification: SystemNotification,
        resolvedBundleID: String? = nil
    ) -> [String] {
        var result: [String] = []
        for candidate in [notification.bundleID, resolvedBundleID].compactMap({ $0 }) {
            let normalized = normalizeBundleIdentifier(candidate)
            guard !normalized.isEmpty, !result.contains(normalized) else { continue }
            result.append(normalized)
        }
        return result
    }

    private func isLaunchable(_ bundleID: String) -> Bool {
        let workspace = NSWorkspace.shared
        return workspace.urlForApplication(withBundleIdentifier: bundleID) != nil
            || workspace.runningApplications.contains { application in
                guard !application.isTerminated,
                      let applicationBundleID = application.bundleIdentifier else { return false }
                return normalizeBundleIdentifier(applicationBundleID) == bundleID
            }
    }

    private func launchApplication(at appURL: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
