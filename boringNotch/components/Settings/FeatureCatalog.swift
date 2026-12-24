//
//  FeatureCatalog.swift
//  boringNotch
//
//  One list describing every feature that has a settings page: what it is,
//  where its settings live, and (when it has a master switch) which setting
//  that is. The Overview dashboard and the settings search are built from it.
//

import Defaults
import SwiftUI

struct FeatureEntry: Identifiable {
    enum Group: String, CaseIterable, Identifiable {
        case music, notifications, files, productivity, system
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .music: "Music"
            case .notifications: "Notifications & devices"
            case .files: "Files & clipboard"
            case .productivity: "Productivity"
            case .system: "System"
            }
        }
    }

    let id: String
    let title: String
    let summary: String
    let symbol: String
    let tab: SettingsTab
    let group: Group
    var keywords: [String] = []
    /// The on/off setting that is the feature's master switch, if it has one.
    var master: Defaults.Key<Bool>?
    /// The tour version that introduced it (for "What's new").
    var since: Int?
}

enum FeatureCatalog {
    static let features: [FeatureEntry] = [
        // Music
        .init(id: "visualizer", title: String(localized: "Audio visualizer"), summary: String(localized: "Bars, dots, wave or liquid under the closed notch, with tempo, drops and auto style."),
              symbol: "waveform", tab: .visualizer, group: .music, keywords: ["spectrum", "beat", "bpm", "glow", "tempo", "style"], master: .showNotchVisualizer, since: 2),
        .init(id: "lyrics", title: String(localized: "Lyrics in the visualizer"), summary: String(localized: "Synced lyrics between the bars, filled word by word and kept offline."),
              symbol: "text.quote", tab: .visualizer, group: .music, keywords: ["karaoke", "song", "words"], master: .notchVisualizerLyrics, since: 2),
        .init(id: "glow", title: String(localized: "Screen-edge glow"), summary: String(localized: "A soft album-coloured glow along the top of the screen that follows the beat."),
              symbol: "sun.max", tab: .visualizer, group: .music, keywords: ["ambient", "light", "reduce motion"], master: .notchVisualizerEdgeGlow, since: 2),
        .init(id: "toast", title: String(localized: "Song-change toast"), summary: String(localized: "The artwork drops out of the notch when a new song starts."),
              symbol: "music.note", tab: .activities, group: .music, keywords: ["track", "artwork"], master: .trackChangeToast),
        .init(id: "media", title: String(localized: "Media controls"), summary: String(localized: "Now-playing source, sneak peek, lyrics under the artist and player look."),
              symbol: "play.rectangle", tab: .media, group: .music, keywords: ["spotify", "apple music", "player", "sneak peek", "tint", "waveform"]),
        .init(id: "coverviz", title: String(localized: "Cover-coloured visualizer"), summary: String(localized: "Bars take the colours of the album art, can show the cover through them, and crossfade between tracks."),
              symbol: "paintpalette", tab: .visualizer, group: .music, keywords: ["album", "artwork", "colour", "color", "cover", "reflection"], master: .notchVisualizerAlbumColors, since: 3),
        .init(id: "performance", title: String(localized: "Battery saver for animations"), summary: String(localized: "Runs the visualizer at 30 fps on battery or in Low Power Mode."),
              symbol: "bolt.badge.clock", tab: .visualizer, group: .music, keywords: ["performance", "fps", "power", "cpu", "low power"], since: 2),

        // Notifications & devices
        .init(id: "notifications", title: String(localized: "Notifications in the notch"), summary: String(localized: "System notifications drop out of the notch as a water drop."),
              symbol: "bell.badge", tab: .notifications, group: .notifications, keywords: ["banner", "focus", "privacy", "drop", "sound", "haptic"], master: .notificationDrop),
        .init(id: "devices", title: String(localized: "Device banners"), summary: String(localized: "AirPods and speakers announce themselves, with battery warnings, a chime and per-device volume."),
              symbol: "airpodspro", tab: .notifications, group: .notifications, keywords: ["bluetooth", "airpods", "battery", "output", "volume", "chime", "usb"], master: .deviceBanners, since: 2),
        .init(id: "timeleft", title: String(localized: "Battery time left"), summary: String(localized: "Banners say how long a device should work, learned from how it drained before."),
              symbol: "timer", tab: .notifications, group: .notifications, keywords: ["minutes", "estimate", "drain", "earbud"], since: 3),
        .init(id: "battery", title: String(localized: "Battery indicator"), summary: String(localized: "Battery level and power-status pop-ups in the notch."),
              symbol: "battery.100.bolt", tab: .battery, group: .notifications, keywords: ["charging", "wattage", "power"], master: .showBatteryIndicator),
        .init(id: "osd", title: String(localized: "Volume and brightness HUD"), summary: String(localized: "Replaces the system on-screen display with one in the notch."),
              symbol: "dial.medium.fill", tab: .osd, group: .notifications, keywords: ["osd", "hud", "brightness", "volume", "lunar", "betterdisplay"], master: .osdReplacement),

        // Files & clipboard
        .init(id: "shelf", title: String(localized: "Shelf"), summary: String(localized: "Drop files on the notch to keep them, share them, or act on them."),
              symbol: "tray.and.arrow.down", tab: .shelf, group: .files, keywords: ["drag", "drop", "airdrop", "files", "quick share"], master: .boringShelf),
        .init(id: "clipboard", title: String(localized: "Clipboard history"), summary: String(localized: "Search, pin, clean up and quick-paste what you copied."),
              symbol: "list.clipboard", tab: .shelf, group: .files, keywords: ["paste", "copy", "pin", "search", "json", "link", "encrypted", "exclude"], master: .clipboardHistoryEnabled, since: 2),
        .init(id: "downloads", title: String(localized: "Downloads and transfers"), summary: String(localized: "Progress ring, speed, time left, cancel and finished-file actions."),
              symbol: "arrow.down.circle", tab: .activities, group: .files, keywords: ["download", "upload", "time machine", "airdrop", "copy", "progress", "eta"], master: .downloadActivity, since: 2),
        .init(id: "convert", title: String(localized: "Convert and undo"), summary: String(localized: "Convert images, resize, merge PDFs from the drop zone, with an Undo chip for moves and conversions."),
              symbol: "arrow.triangle.2.circlepath", tab: .shelf, group: .files, keywords: ["heic", "jpeg", "pdf", "resize", "merge", "undo"], since: 3),
        .init(id: "dropzone", title: String(localized: "Drop-zone actions"), summary: String(localized: "Copy a path or Markdown link, AirDrop, zip or move a dropped file."),
              symbol: "doc.on.clipboard", tab: .shelf, group: .files, keywords: ["path", "markdown", "compress", "zip", "move"], master: .dropZoneCopyPath, since: 2),

        // Productivity
        .init(id: "tasks", title: String(localized: "Daily tasks"), summary: String(localized: "Plan your morning, review your evening, sync with Reminders."),
              symbol: "checklist", tab: .tasks, group: .productivity, keywords: ["todo", "reminders", "plan", "review", "streak", "quick add"]),
        .init(id: "intents", title: String(localized: "Siri, Spotlight and Shortcuts"), summary: String(localized: "Add or complete a task by voice, from Spotlight, or in a shortcut."),
              symbol: "mic", tab: .tasks, group: .productivity, keywords: ["siri", "shortcuts", "app intents", "voice", "spotlight"], since: 2),
        .init(id: "calendar", title: String(localized: "Calendar"), summary: String(localized: "Upcoming events and reminders in the open notch."),
              symbol: "calendar", tab: .calendar, group: .productivity, keywords: ["events", "meeting", "reminders", "week"], master: .showCalendar),
        .init(id: "mirror", title: String(localized: "Mirror"), summary: String(localized: "A quick look at yourself in the notch."),
              symbol: "video", tab: .mirror, group: .productivity, keywords: ["camera", "webcam", "selfie"]),
        .init(id: "buddy", title: String(localized: "Buddy"), summary: String(localized: "A little character that lives by the notch and reacts to what you do."),
              symbol: "face.smiling", tab: .buddy, group: .productivity, keywords: ["pet", "potato", "outfit", "character", "menu bar"], master: .buddyEnabled),

        // System
        .init(id: "notch", title: String(localized: "Notch behaviour"), summary: String(localized: "Height, hover to open, gestures, haptics and animation speed."),
              symbol: "rectangle.topthird.inset.filled", tab: .notch, group: .system, keywords: ["hover", "gesture", "haptic", "compact", "size", "shadow", "corner"]),
        .init(id: "appearance", title: String(localized: "Appearance"), summary: String(localized: "Accent colour and idle animation."),
              symbol: "paintbrush", tab: .appearance, group: .system, keywords: ["accent", "colour", "color", "face", "theme"]),
        .init(id: "general", title: String(localized: "General"), summary: String(localized: "Launch at login, menu bar icon, language and which display shows the notch."),
              symbol: "gear", tab: .general, group: .system, keywords: ["login", "startup", "language", "display", "monitor", "menu bar icon"]),
        .init(id: "shortcuts", title: String(localized: "Keyboard shortcuts"), summary: String(localized: "Open the notch, quick-add a task, toggle sneak peek, paste from history."),
              symbol: "keyboard", tab: .shortcuts, group: .system, keywords: ["hotkey", "key", "binding", "quick paste"]),
        .init(id: "layout", title: String(localized: "Layout and presets"), summary: String(localized: "Reorder modules and tabs, choose the opening tab, save presets."),
              symbol: "rectangle.3.group", tab: .layout, group: .system, keywords: ["order", "tabs", "modules", "preset", "compact", "home"], since: 4),
        .init(id: "search", title: String(localized: "Search and pins"), summary: String(localized: "One search across files, clipboard, lyrics and commands; pin anything you reach for."),
              symbol: "magnifyingglass", tab: .layout, group: .files, keywords: ["find", "pin", "command", "spotlight"], since: 4),
        .init(id: "feel", title: String(localized: "Haptics, sound & motion"), summary: String(localized: "Taps, sounds and fluid animation with a Try button for each."),
              symbol: "hand.tap", tab: .feel, group: .system, keywords: ["haptic", "sound", "spring", "animation", "volume"], since: 4),
        .init(id: "features", title: String(localized: "Feature switches"), summary: String(localized: "Turn each new feature on or off, or go back to the recommended set."),
              symbol: "switch.2", tab: .features, group: .system, keywords: ["flags", "opt-in", "recommended", "reset"], since: 4),
        .init(id: "accessibility", title: String(localized: "Accessibility"), summary: String(localized: "Reduce motion, reduce transparency and increase contrast, in the notch only."),
              symbol: "accessibility", tab: .accessibility, group: .system, keywords: ["motion", "transparency", "contrast", "vision"], since: 4),
        .init(id: "comfort", title: String(localized: "Eyes & screen"), summary: String(localized: "Eye-break reminders, night dimming and walk-away dimming."),
              symbol: "eye", tab: .comfort, group: .productivity, keywords: ["eye", "break", "night", "dim", "proximity", "walk away", "brightness", "camera"], since: 4),
        .init(id: "watch", title: String(localized: "Apple Watch"), summary: String(localized: "Control music, slides, volume and the clipboard from your wrist."),
              symbol: "applewatch", tab: .watch, group: .productivity, keywords: ["watch", "clicker", "slides", "remote", "wrist", "pairing"], since: 4),
        .init(id: "extras", title: String(localized: "Utilities"), summary: String(localized: "QR codes, message to yourself and a Low Power Mode toggle."),
              symbol: "wrench.and.screwdriver", tab: .extras, group: .productivity, keywords: ["qr", "imessage", "message", "low power", "battery"], since: 4),
        .init(id: "diagnostics", title: String(localized: "Diagnostics"), summary: String(localized: "See which permissions and helpers are missing and jump to fix them."),
              symbol: "stethoscope", tab: .diagnostics, group: .system, keywords: ["permissions", "accessibility", "problem", "help", "report"], since: 4),
        .init(id: "tour", title: String(localized: "Feature tour"), summary: String(localized: "Replay the tour of what the notch can do."),
              symbol: "sparkles", tab: .activities, group: .system, keywords: ["onboarding", "help", "what's new", "introduction"]),
    ]

    /// Features introduced by the latest tour version.
    static var whatsNew: [FeatureEntry] { features.filter { $0.since == FeatureTour.version } }

    static func search(_ query: String) -> [FeatureEntry] {
        SettingsSearch.rank(features, query: query) { ($0.title, $0.summary, $0.keywords) }
    }
}
