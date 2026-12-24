//
//  boringNotchApp.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan  Goswami  on 02/08/24.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import Sparkle
import SwiftUI

@MainActor
enum LegacyAppBundleMigration {
    static let legacyBundleName = BoringNotchAppBundleNames.legacy
    static let currentBundleName = BoringNotchAppBundleNames.current
    static var isRelaunching = false

    enum MigrationError: Swift.Error {
        case destinationExists(URL)
    }

    static func destinationURL(for bundleURL: URL) -> URL? {
        guard bundleURL.lastPathComponent == legacyBundleName else { return nil }
        return bundleURL.deletingLastPathComponent()
            .appendingPathComponent(currentBundleName, isDirectory: true)
    }

    @discardableResult
    static func migrateIfNeeded(
        at bundleURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL? {
        guard let destinationURL = destinationURL(for: bundleURL) else { return nil }
        guard !fileManager.fileExists(atPath: destinationURL.path) else {
            throw MigrationError.destinationExists(destinationURL)
        }

        try fileManager.moveItem(at: bundleURL, to: destinationURL)
        return destinationURL
    }
}

@main
struct DynamicNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Default(.menubarIcon) var showMenuBarIcon
    @Environment(\.openWindow) var openWindow

    private let sparkleUpdaterDelegate: BoringSparkleUpdaterDelegate
    let updaterController: SPUStandardUpdaterController

    init() {
        // Before anything reads a preference, so renamed keys are already in place.
        SettingsMigration.migrate()
        #if DEBUG
        OTPDetector.runSelfCheck()
        #endif
        let sparkleUpdaterDelegate = BoringSparkleUpdaterDelegate()
        self.sparkleUpdaterDelegate = sparkleUpdaterDelegate
        updaterController = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: sparkleUpdaterDelegate, userDriverDelegate: nil)
        SoftwareUpdateStore.updater = updaterController.updater

        // Initialize the settings window controller with the updater controller
        SettingsWindowController.shared.setUpdaterController(updaterController)

        let updaterController = self.updaterController
        Task { @MainActor in
            let sourceURL = Bundle.main.bundleURL
            if let destinationURL = LegacyAppBundleMigration.destinationURL(for: sourceURL) {
                let migrated = await XPCHelperClient.shared.migrateLegacyAppBundle(
                    from: sourceURL,
                    to: destinationURL
                )
                if migrated {
                    ApplicationRelauncher.restart(at: destinationURL) {
                        LegacyAppBundleMigration.isRelaunching = true
                    }
                    return
                }
                NSLog("Failed to migrate legacy Boring Notch app bundle at %@", sourceURL.path)
            }
            updaterController.startUpdater()
        }
    }

    var body: some Scene {
        MenuBarExtra("boring.notch", systemImage: "sparkle", isInserted: $showMenuBarIcon) {
            Button("Settings") {
                DispatchQueue.main.async {
                    SettingsWindowController.shared.showWindow()
                }
            }
            .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
            CheckForUpdatesView(updater: updaterController.updater)
            Button("Restart Boring Notch") {
                ApplicationRelauncher.restart()
            }
            Button("Quit", role: .destructive) {
                NSApplication.shared.terminate(self)
            }
            .keyboardShortcut(KeyEquivalent("Q"), modifiers: .command)
        }
    }
}

@MainActor
enum SoftwareUpdateStore {
    static var updater: SPUUpdater?
}

@MainActor
final class BoringSparkleUpdaterDelegate: NSObject, SPUUpdaterDelegate {
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        false
    }

    @objc func feedURLString(for updater: SPUUpdater) -> String? {
        Defaults[.updateChannel].feedURLString
    }

    @objc func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        Defaults[.updateChannel].allowedSparkleChannels
    }
}

/// App-lifecycle glue: shortcuts, onboarding, termination, observer wiring.
/// All notch-window / per-screen view-model / drag-detector lifecycle lives
/// in `NotchWindowManager` (see managers/NotchWindowManager.swift).
final class AppDelegate: NSObject, NSApplicationDelegate {
    let camera = CameraModel()
    var statusItem: NSStatusItem?
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    var quickShareService = QuickShareService.shared
    var closeNotchTask: Task<Void, Never>?
    private lazy var windowManager = NotchWindowManager(camera: camera)
    private var onboardingWindowController: NSWindowController?
    private var screenLockedObserver: Any?
    private var screenUnlockedObserver: Any?
    private var observers: [Any] = []
    private var activeDisplayObserver: NSObjectProtocol?
    private var displayModeTask: Task<Void, Never>?
    private var observedDisplayMode: DisplayMode?

    /// Kept for existing internal readers; the state itself moved to the manager.
    var windows: [String: NSWindow] { windowManager.windows }
    var viewModels: [String: BoringViewModel] { windowManager.viewModels }
    var window: NSWindow? { windowManager.window }
    var vm: BoringViewModel { windowManager.primaryViewModel }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    @MainActor
    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        SettingsWindowController.shared.showWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        LifecycleLog.logQuitRequest()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        LifecycleLog.log("applicationWillTerminate (relaunching=\(LegacyAppBundleMigration.isRelaunching))")
        if LegacyAppBundleMigration.isRelaunching { return }

        // Flush debounced shelf persistence to avoid losing recent changes
        ShelfStateViewModel.shared.flushSync()

        NotificationCenter.default.removeObserver(self)
        if let observer = screenLockedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            screenLockedObserver = nil
        }
        if let observer = screenUnlockedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            screenUnlockedObserver = nil
        }
        MainActor.assumeIsolated {
            MusicManager.shared.destroy()
            windowManager.cleanup()
        }
        BetterDisplayManager.shared.stopObserving()
        LunarManager.shared.stopListening()
        LunarManager.shared.configureLunarOSD(hide: false)
        XPCHelperClient.shared.stopMonitoringAccessibilityAuthorization()

        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()

        displayModeTask?.cancel()
        MainActor.assumeIsolated { setActiveDisplayObserver(enabled: false, reposition: false) }
    }

    @MainActor
    func onScreenLocked(_ notification: Notification) {
        windowManager.screenLocked()
    }

    @MainActor
    func onScreenUnlocked(_ notification: Notification) {
        windowManager.screenUnlocked()
    }

    private var settingsObservers = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        LifecycleLog.start()
        SettingsWindowController.shared.setCamera(camera)
        migrateDisplayModeIfNeeded()
        DeviceConnectionMonitor.shared.start()
        DeviceVolumeMemory.shared.start()
        PerformanceGovernor.shared.start()
        NightModeClock.shared.start()
        EyeBreakManager.shared.refresh()
        WatchBridge.shared.refresh()
        ProximityGuard.shared.start()
        ProximityDimController.shared.refresh()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            // The brightness is also remembered on disk, so a quit that is too quick to finish still gets put right at next launch.
            Task { @MainActor in await ProximityDimController.shared.restoreNow() }
        }
        // Re-evaluate night mode and proximity when settings change (debounced, and cheap when nothing relevant moved).
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { _ in
                Task { @MainActor in
                    ProximityGuard.shared.refresh()
                    ProximityDimController.shared.refresh()
                    EyeBreakManager.shared.refresh()
                    WatchBridge.shared.refresh()
                    NightModeClock.shared.refresh()
                }
            }
            .store(in: &settingsObservers)
        EdgeGlowController.shared.start()
        CardOSDController.shared.start()
        #if DEBUG
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.boringNotch.debugOpenSettingsTab"), object: nil, queue: .main) { _ in
            SettingsWindowController.shared.showWindow()
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.boringNotch.debugOSD"), object: nil, queue: .main) { note in
            let kind = note.userInfo?["type"] as? String ?? "volume"
            let value = CGFloat(Double(note.userInfo?["value"] as? String ?? "") ?? 0.5)
            BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: kind == "brightness" ? .brightness : .volume, value: value)
        }
        #endif
        TaskManager.shared.start()
        BuddyMenuBarController.shared.start()
        BuddyAppWatcher.shared.start()
        DownloadWatcher.shared.start()
        ClipboardHistory.shared.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenConfigurationDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.selectedScreenChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowManager.adjustWindowPosition(changeAlpha: true)
                self?.windowManager.setupDragDetectors()
            }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.notchHeightChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowManager.adjustWindowPosition()
                self?.windowManager.setupDragDetectors()
            }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name.expandedDragDetectionChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.windowManager.setupDragDetectors()
            }
        })

        // Use closure-based observers for DistributedNotificationCenter and keep tokens for removal
        screenLockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(rawValue: "com.apple.screenIsLocked"),
            object: nil, queue: .main) { [weak self] notification in
                Task { @MainActor in
                    self?.onScreenLocked(notification)
                }
        }

        screenUnlockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(rawValue: "com.apple.screenIsUnlocked"),
            object: nil, queue: .main) { [weak self] notification in
                Task { @MainActor in
                    self?.onScreenUnlocked(notification)
                }
        }

        KeyboardShortcuts.onKeyDown(for: .toggleSneakPeek) { [weak self] in
            guard let self = self else { return }
            if Defaults[.sneakPeekStyles] == .inline {
                let newStatus = !self.coordinator.expandingView.show
                self.coordinator.toggleExpandingView(status: newStatus, type: .music)
                KeyboardShortcuts.onKeyUp(for: .toggleSneakPeek) {
                    self.coordinator.toggleSneakPeek(
                        status: !self.coordinator.isAnySneakPeekShowing,
                        type: .music
                    )
                }
            } else {
                self.coordinator.toggleSneakPeek(
                    status: !self.coordinator.isAnySneakPeekShowing,
                    type: .music,
                    duration: 3.0
                )
            }
        }

        KeyboardShortcuts.onKeyDown(for: .quickAddTask) {
            Task { @MainActor in QuickAddController.shared.toggle() }
        }

        KeyboardShortcuts.onKeyDown(for: .toggleNotchOpen) { [weak self] in
            Task { [weak self] in
                guard let self = self else { return }

                let mouseLocation = NSEvent.mouseLocation

                var viewModel = self.vm

                if Defaults[.displayMode] == .allDisplays {
                    for screen in NSScreen.screens {
                        if screen.frame.contains(mouseLocation) {
                            if let uuid = screen.displayUUID, let screenViewModel = self.viewModels[uuid] {
                                viewModel = screenViewModel
                                break
                            }
                        }
                    }
                }

                self.closeNotchTask?.cancel()
                self.closeNotchTask = nil

                switch viewModel.notchState {
                case .closed:
                    var didOpen = false
                    await MainActor.run {
                        didOpen = viewModel.open()
                    }
                    guard didOpen else { return }

                    let task = Task { [weak viewModel] in
                        do {
                            try await Task.sleep(for: .seconds(3))
                            await MainActor.run {
                                viewModel?.close()
                            }
                        } catch { }
                    }
                    self.closeNotchTask = task
                case .open:
                    await MainActor.run {
                        viewModel.close()
                    }
                }
            }
        }

        // Sync notch height with real value on app launch if mode is matchRealNotchSize
        syncNotchHeightIfNeeded()

        windowManager.prepareInitialWindows()

        displayModeTask = Task { @MainActor [weak self] in
            for await mode in Defaults.updates(.displayMode, initial: true) {
                guard let self else { return }

                let previousMode = self.observedDisplayMode
                self.observedDisplayMode = mode

                if let previousMode, (previousMode == .allDisplays) != (mode == .allDisplays) {
                    self.windowManager.cleanupWindows(shouldInvert: true)
                }

                self.setActiveDisplayObserver(enabled: mode == .activeDisplay, reposition: false)
                self.windowManager.adjustWindowPosition(changeAlpha: true)
                self.windowManager.setupDragDetectors()
            }
        }

        if coordinator.firstLaunch {
            DispatchQueue.main.async {
                self.showOnboardingWindow()
            }
            playWelcomeSound()
        }

        // Existing users see the feature tour once after an update; Settings
        // can reopen it any time.
        observers.append(NotificationCenter.default.addObserver(forName: .showFeatureTour, object: nil, queue: .main) { [weak self] note in
            let whatsNew = (note.userInfo?["whatsNew"] as? Bool) ?? false
            MainActor.assumeIsolated { self?.presentFeatureTour(whatsNewOnly: whatsNew) }
        })
        if !coordinator.firstLaunch, Defaults[.featureTourSeen] < FeatureTour.version {
            // Someone who has seen the tour before only needs the pages added since.
            let seenBefore = Defaults[.featureTourSeen] > 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.presentFeatureTour(whatsNewOnly: seenBefore)
            }
        }

        // make sure OSD subsystems are in the right state now that initial
        // notch windows have been created/cleaned up
        coordinator.applyOSDSources()
    }

    private func migrateDisplayModeIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "displayMode") == nil else { return }

        let mode: DisplayMode
        if Defaults[.showOnAllDisplays] {
            mode = .allDisplays
        } else if Defaults[.followActiveDisplay] {
            mode = .activeDisplay
        } else if Defaults[.automaticallySwitchDisplay] {
            mode = .fallbackIfPreferredUnavailable
        } else {
            mode = .preferredDisplay
        }

        Defaults[.displayMode] = mode
    }

    private static let activeDisplayDidChangeNotification =
        Notification.Name("NSWorkspaceActiveDisplayDidChangeNotification")

    @MainActor
    private func setActiveDisplayObserver(enabled: Bool, reposition: Bool = true) {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        if enabled {
            guard activeDisplayObserver == nil else { return }

            activeDisplayObserver = workspaceCenter.addObserver(
                forName: Self.activeDisplayDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.windowManager.adjustWindowPosition(changeAlpha: true)
                    self.windowManager.setupDragDetectors()
                }
            }
        } else if let observer = activeDisplayObserver {
            workspaceCenter.removeObserver(observer)
            activeDisplayObserver = nil
        }

        guard reposition else { return }

        windowManager.adjustWindowPosition(changeAlpha: true)
        windowManager.setupDragDetectors()
    }

    func playWelcomeSound() {
        let audioPlayer = AudioPlayer()
        audioPlayer.play(fileName: "boring", fileExtension: "m4a")
    }

    @objc func screenConfigurationDidChange() {
        windowManager.screenConfigurationDidChange()
    }

    @objc func togglePopover(_ sender: Any?) {
        if window?.isVisible == true {
            window?.orderOut(nil)
        } else {
            window?.orderFrontRegardless()
        }
    }

    @objc func showMenu() {
        statusItem?.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func quitAction() {
        NSApplication.shared.terminate(self)
    }

    @MainActor
    private func presentFeatureTour(whatsNewOnly: Bool) {
        // A finished onboarding window keeps its old state; start fresh.
        onboardingWindowController?.close()
        onboardingWindowController = nil
        showOnboardingWindow(step: .featureTour, whatsNewOnly: whatsNewOnly)
    }

    private func showOnboardingWindow(step: OnboardingStep = .welcome, whatsNewOnly: Bool = false) {
        if onboardingWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                styleMask: [.titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.center()
            window.title = String(localized: "Onboarding")
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.level = .floating
            window.contentView = NSHostingView(
                rootView: OnboardingView(
                    step: step,
                    tourOnly: step == .featureTour,
                    whatsNewOnly: whatsNewOnly,
                    updater: SoftwareUpdateStore.updater,
                    onFinish: {
                        window.orderOut(nil)
//                        NSApp.setActivationPolicy(.accessory)
                        window.close()
                        NSApp.deactivate()
                    },
                    onOpenSettings: {
                        window.close()
                        SettingsWindowController.shared.showWindow()
                    }
                ))
            window.isRestorable = false
            window.identifier = NSUserInterfaceItemIdentifier("OnboardingWindow")

            onboardingWindowController = NSWindowController(window: window)
        }

//        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindowController?.window?.level = .floating
        onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
        onboardingWindowController?.window?.orderFrontRegardless()
    }
}

// MARK: - Lifecycle breadcrumbs

/// Diagnostic log for unexplained quits (e.g. around lid close / sleep).
/// Sandboxed, so it lands in ~/Library/Containers/theboringteam.boringnotch/Data/Library/Logs/BoringNotch-lifecycle.log. After an unexpected exit the last lines say how it ended:
///  - "quit request" with a sender  -> another process asked us to quit
///  - "quit request" with no sender -> terminate() called from inside the app
///  - "signal N"                    -> SIGTERM/SIGHUP/... delivered
///  - "atexit"                      -> exit() called from somewhere
///  - log just ends at a heartbeat  -> SIGKILL, crash or jetsam (no chance to log)
enum LifecycleLog {
    nonisolated(unsafe) private static var fd: Int32 = -1
    nonisolated(unsafe) private static var heartbeat: DispatchSourceTimer?
    nonisolated(unsafe) private static var observers: [NSObjectProtocol] = []

    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/BoringNotch-lifecycle.log")

    @MainActor
    static func start() {
        guard fd < 0 else { return }
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 1_000_000 {
            let old = logURL.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: logURL, to: old)
        }
        fd = open(logURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)

        let info = Bundle.main.infoDictionary
        log("LAUNCH pid=\(getpid()) ppid=\(getppid()) v\(info?["CFBundleShortVersionString"] ?? "?") path=\(Bundle.main.bundlePath)")

        atexit { LifecycleLog.log("atexit (process leaving via exit())") }
        NSSetUncaughtExceptionHandler { e in
            LifecycleLog.log("uncaught exception \(e.name.rawValue): \(e.reason ?? "")\n\(e.callStackSymbols.joined(separator: "\n"))")
        }
        for sig in [SIGTERM, SIGHUP, SIGINT, SIGQUIT, SIGPIPE] {
            signal(sig) { s in
                LifecycleLog.logSignal(s)
                signal(s, SIG_DFL)
                raise(s)
            }
        }

        let ws = NSWorkspace.shared.notificationCenter
        let wsEvents: [(Notification.Name, String)] = [
            (NSWorkspace.willSleepNotification, "willSleep"),
            (NSWorkspace.didWakeNotification, "didWake"),
            (NSWorkspace.screensDidSleepNotification, "screensDidSleep"),
            (NSWorkspace.screensDidWakeNotification, "screensDidWake"),
            (NSWorkspace.sessionDidResignActiveNotification, "sessionDidResignActive"),
            (NSWorkspace.sessionDidBecomeActiveNotification, "sessionDidBecomeActive"),
            (NSWorkspace.willPowerOffNotification, "willPowerOff"),
        ]
        for (name, label) in wsEvents {
            observers.append(ws.addObserver(forName: name, object: nil, queue: nil) { _ in log(label) })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil
        ) { _ in
            let frames = NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: " ")
            log("screenParametersChanged count=\(NSScreen.screens.count) \(frames)")
        })

        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { log("heartbeat") }
        timer.resume()
        heartbeat = timer
    }

    /// Call from applicationShouldTerminate: reports who asked us to quit, if anyone.
    static func logQuitRequest() {
        let event = NSAppleEventManager.shared().currentAppleEvent
        guard let event else {
            log("quit request: no Apple event (terminate() called from inside the app)\n\(Thread.callStackSymbols.joined(separator: "\n"))")
            return
        }
        let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        var senderName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        if senderName.isEmpty {
            var buf = [CChar](repeating: 0, count: 256)
            proc_name(pid, &buf, 256)
            senderName = String(cString: buf)
        }
        let reasonCode = event.attributeDescriptor(forKeyword: 0x7768_793F /* 'why?' */)?.enumCodeValue ?? 0
        log("quit request: Apple event '\(fourCC(event.eventClass))/\(fourCC(event.eventID))' from pid=\(pid) (\(senderName)) reason='\(fourCC(reasonCode))'")
    }

    static func log(_ message: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"
        let line = "\(f.string(from: Date())) [\(getpid())] \(message)\n"
        let fd = fd >= 0 ? fd : STDERR_FILENO
        _ = line.withCString { write(fd, $0, strlen($0)) }
    }

    private static func logSignal(_ s: Int32) {
        // Keep this simple: it runs in signal context.
        var digits = [UInt8]("!! signal ".utf8)
        digits.append(contentsOf: String(s).utf8)
        digits.append(10)
        _ = digits.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
    }

    private static func fourCC(_ code: UInt32) -> String {
        guard code != 0 else { return "-" }
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .macOSRoman) ?? String(code)
    }
}
