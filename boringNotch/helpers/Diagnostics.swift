//
//  Diagnostics.swift
//  boringNotch
//
//  A self-check: which permissions and helpers the notch needs, which are missing, and
//  a button to the right System Settings pane for each. The report you can copy contains
//  versions and on/off states only: no names, files, clipboard contents or addresses.
//

import AVFoundation
import AppKit
import Defaults
import EventKit
import Foundation

struct DiagnosticItem: Identifiable, Equatable {
    enum Status: Equatable {
        case ok, needsAction, unknown
        var symbol: String {
            switch self {
            case .ok: "checkmark.circle.fill"
            case .needsAction: "exclamationmark.triangle.fill"
            case .unknown: "questionmark.circle"
            }
        }
        var word: String {
            switch self {
            case .ok: "OK"
            case .needsAction: "Needs attention"
            case .unknown: "Unknown"
            }
        }
    }

    let id: String
    let title: String
    let usedBy: String
    var status: Status
    var detail: String?
    /// A System Settings pane that fixes it.
    var fix: URL?
}

enum Diagnostics {
    static func pane(_ anchor: String) -> URL? { URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") }

    /// Maps an EventKit/AVFoundation-style answer to a status. Pure.
    static func status(granted: Bool?, needed: Bool = true) -> DiagnosticItem.Status {
        guard needed else { return .ok }
        switch granted {
        case true?: return .ok
        case false?: return .needsAction
        case nil: return .unknown
        }
    }

    @MainActor
    static func run() async -> [DiagnosticItem] {
        var items: [DiagnosticItem] = []

        let helperAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
        items.append(.init(id: "accessibility", title: String(localized: "Accessibility (helper)"),
                           usedBy: String(localized: "Mirroring system notifications, hiding the native volume HUD, quick paste"),
                           status: status(granted: helperAuthorized), detail: helperAuthorized ? nil : String(localized: "macOS revokes this each time the app is rebuilt or moved."),
                           fix: pane("Privacy_Accessibility")))

        let watcher = await XPCHelperClient.shared.notificationWatcherActive()
        items.append(.init(id: "watcher", title: String(localized: "Notification mirroring"), usedBy: String(localized: "Notifications in the notch"),
                           status: Defaults[.notificationDrop] ? (watcher ? .ok : .needsAction) : .ok,
                           detail: Defaults[.notificationDrop] ? nil : String(localized: "Switched off in settings."), fix: pane("Privacy_Accessibility")))

        let downloads = (try? FileManager.default.contentsOfDirectory(atPath: DownloadWatcher.downloadsFolder.path)) != nil
        items.append(.init(id: "downloads", title: String(localized: "Downloads folder"), usedBy: String(localized: "Download progress, Convert and Undo"),
                           status: status(granted: downloads), fix: pane("Privacy_FilesAndFolders")))

        let calendar = EKEventStore.authorizationStatus(for: .event)
        items.append(.init(id: "calendar", title: String(localized: "Calendar"), usedBy: String(localized: "Upcoming events in the open notch"),
                           status: status(granted: calendar == .fullAccess || calendar == .authorized, needed: Defaults[.showCalendar]),
                           fix: pane("Privacy_Calendars")))

        let reminders = EKEventStore.authorizationStatus(for: .reminder)
        items.append(.init(id: "reminders", title: String(localized: "Reminders"), usedBy: String(localized: "Syncing daily tasks with Reminders"),
                           status: status(granted: reminders == .fullAccess || reminders == .authorized, needed: Defaults[.tasksReminderSync]),
                           fix: pane("Privacy_Reminders")))

        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        items.append(.init(id: "camera", title: String(localized: "Camera"), usedBy: String(localized: "The mirror"),
                           status: status(granted: camera == .authorized, needed: Defaults[.showMirror]), fix: pane("Privacy_Camera")))

        let bluetooth = Defaults[.proximityDeviceAddress].isEmpty || FeatureFlag.proximity.isEnabled == false
        items.append(.init(id: "proximity", title: String(localized: "Proximity device"), usedBy: String(localized: "Hiding private content when you walk away"),
                           status: bluetooth ? .ok : (ProximityGuard.shared.deviceConnected ? .ok : .needsAction),
                           detail: bluetooth ? String(localized: "Not in use.") : (ProximityGuard.shared.deviceConnected ? nil : String(localized: "The chosen device isn't connected.")),
                           fix: pane("Privacy_Bluetooth")))
        return items
    }

    /// A copyable report: versions and states, nothing personal. Pure.
    static func report(items: [DiagnosticItem], appVersion: String, build: String, system: String, schema: Int, enabledFeatures: [String]) -> String {
        var lines = [
            "Boring Notch \(appVersion) (\(build))",
            "macOS \(system)",
            "Settings schema \(schema)",
            "",
            "Checks:",
        ]
        lines += items.map { "  \($0.status.word): \($0.title)" + ($0.detail.map { " — \($0)" } ?? "") }
        lines += ["", "Features on: " + (enabledFeatures.isEmpty ? "none" : enabledFeatures.joined(separator: ", "))]
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func currentReport(items: [DiagnosticItem]) -> String {
        let info = Bundle.main.infoDictionary
        return report(
            items: items,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "?",
            build: info?["CFBundleVersion"] as? String ?? "?",
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            schema: SettingsMigration.currentVersion,
            enabledFeatures: FeatureFlag.allCases.filter(\.isEnabled).map(\.rawValue))
    }
}
