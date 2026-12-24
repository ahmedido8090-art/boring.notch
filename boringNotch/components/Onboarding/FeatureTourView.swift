//
//  FeatureTourView.swift
//  boringNotch
//
//  A short, interactive tour of the newer features. Shown at the end of
//  onboarding, once to existing users after an update, and on demand from
//  Settings → Activities. Every page has a "Try it" button that plays the
//  feature on the real notch.
//

import Defaults
import SwiftUI

enum FeatureTour {
    /// Bump when new tour pages are added so existing users see them once.
    /// Each page records the version that introduced it (`since`), so an update
    /// shows only what is new.
    static let version = 4
}

private struct TourPage: Identifiable {
    let id: String
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    let tryTitle: LocalizedStringKey?
    let tryAction: (() -> Void)?
    var showsBuddy = false
    /// The tour version that introduced this page.
    var since = 1
    /// A live mock-up shown in place of the icon.
    var preview: AnyView?
}

struct FeatureTourView: View {
    /// Pages introduced up to this version are skipped (0 = the full tour).
    var sinceVersion = 0
    let onDone: () -> Void
    @State private var index = 0

    private var pages: [TourPage] {
        allPages.filter { $0.since > sinceVersion }
    }

    private var allPages: [TourPage] {
        [
            TourPage(id: "toast", symbol: "music.note", tint: .pink,
                     title: "Song-change toast",
                     text: "When a new song starts, its artwork drops out of the notch with the title, then folds back in.",
                     tryTitle: "Show me", tryAction: { CustomBannerActions.previewTrackToast() }),
            TourPage(id: "notifications", symbol: "bell.badge.fill", tint: .orange,
                     title: "Notifications you can act on",
                     text: "Swipe a dropped notification up to dismiss it, or click it to jump to the app that sent it. Hovering keeps it on screen.",
                     tryTitle: nil, tryAction: nil),
            TourPage(id: "downloads", symbol: "arrow.down.circle.fill", tint: .blue,
                     title: "Downloads at a glance",
                     text: "Browser downloads, Finder copies and AirDrop receives show a progress ring on the notch, and a check when they finish.",
                     tryTitle: "Show me", tryAction: { DownloadWatcher.shared.runDemo() }),
            TourPage(id: "dropzones", symbol: "square.and.arrow.down.fill", tint: .teal,
                     title: "Drag files to the notch",
                     text: "Drag a file toward the notch: it opens to the shelf with three targets. Share it, keep it on the shelf, or copy its path.",
                     tryTitle: nil, tryAction: nil),
            TourPage(id: "tasks", symbol: "checklist", tint: .green,
                     title: "Plan your day, review your day",
                     text: "At a time you choose, the notch drops a note. Write your tasks in the Tasks tab; in the evening, check off what you did and send the rest to tomorrow or delete them. If your Mac was closed, the note drops when you log in.",
                     tryTitle: "Preview the plan drop", tryAction: { TaskManager.shared.fire(.plan) }),
            TourPage(id: "buddy", symbol: "face.smiling.fill", tint: .yellow,
                     title: "Meet your buddy",
                     text: "A little potato lives in your menu bar. He walks around, sits on the edge, fishes, reads, naps in his little bed at night and dances to your music. Click him to say hi. You can rename him, recolour him or turn him off in Settings.",
                     tryTitle: nil, tryAction: nil, showsBuddy: true),
            TourPage(id: "downloads2", symbol: "arrow.down.to.line.circle.fill", tint: .cyan,
                     title: "A Downloads tab on the shelf",
                     text: "Open the shelf's Downloads tab to see speed and time left, cancel a transfer, and drag the finished file out. Reveal it, move it, compress it or AirDrop it in one click. Time Machine backups and iCloud uploads show up too.",
                     tryTitle: "Show me", tryAction: { DownloadWatcher.shared.runDemo() }, since: 2),
            TourPage(id: "dropactions", symbol: "square.stack.3d.up.fill", tint: .mint,
                     title: "Drop a file, pick an action",
                     text: "The “Copy path” zone now keeps going after the drop: copy a Markdown link, AirDrop it, zip it, or move it to a folder.",
                     tryTitle: nil, tryAction: nil, since: 2),
            TourPage(id: "clipboard", symbol: "list.clipboard.fill", tint: .indigo,
                     title: "A smarter clipboard",
                     text: "Search your history, pin what you keep reusing, and right-click to clean up a link, a colour or some JSON. ⌃⌥1–9 pastes an entry straight away. History can be remembered across launches, sealed with a key from your Keychain.",
                     tryTitle: nil, tryAction: nil, since: 2),
            TourPage(id: "devices", symbol: "airpodspro", tint: .purple,
                     title: "Devices that keep you posted",
                     text: "Tap a device banner to choose the sound output. You'll get a heads-up at 20% and 10% battery, a chime that fits the device, and each output can remember its own volume.",
                     tryTitle: "Show me", tryAction: { DeviceConnectionMonitor.shared.showTest() }, since: 2),
            TourPage(id: "shortcuts", symbol: "mic.fill", tint: .red,
                     title: "Ask Siri, Spotlight or Shortcuts",
                     text: "“Add a task in Boring Notch”, “Complete a task”, or “What's left?” work from Spotlight, Siri and the Shortcuts app.",
                     tryTitle: nil, tryAction: nil, since: 2),
            TourPage(id: "coverviz", symbol: "waveform", tint: .pink,
                     title: "A visualizer that wears the cover",
                     text: "Each bar takes the colour of the part of the album art above it. Dark covers keep it calm, bright ones push it harder, and the colours melt into the next song's cover when the track changes. Turn on “Show the cover through the bars” to see the art itself.",
                     tryTitle: nil, tryAction: nil, since: 3, preview: AnyView(CoverBarsPreview())),
            TourPage(id: "glow3", symbol: "sun.max.fill", tint: .orange,
                     title: "A glow that fades into nothing",
                     text: "The ambient glow along the top of the screen now falls off smoothly on every side, in any colour. Fast songs make it livelier, drops flare it, and a notification gives it a quick flash.",
                     tryTitle: nil, tryAction: nil, since: 3, preview: AnyView(GlowPreview())),
            TourPage(id: "dropzone3", symbol: "square.stack.3d.up.fill", tint: .mint,
                     title: "Drop a file, see what you can do",
                     text: "The Copy path zone now grows over the shelf and labels every action. Convert images (HEIC to JPEG, resize), merge PDFs, and press Undo if you move or convert something by mistake.",
                     tryTitle: nil, tryAction: nil, since: 3, preview: AnyView(DropActionsPreview())),
            TourPage(id: "devices3", symbol: "airpodspro", tint: .purple,
                     title: "How long will they last?",
                     text: "Device banners learn how fast each device drains and say how long it should work, right when it connects. You'll also hear when each earbud and the case reach 100%.",
                     tryTitle: "Show me", tryAction: { DeviceConnectionMonitor.shared.showTest() }, since: 3, preview: AnyView(DeviceTimePreview())),
            TourPage(id: "visualizer2", symbol: "waveform.path", tint: .pink,
                     title: "A visualizer that feels the music",
                     text: "It learns the tempo and keeps the rhythm, flashes on drops, can pick its own style for each song, and fills lyrics word by word. Add a soft screen-edge glow if you like. It eases off by itself on battery.",
                     tryTitle: nil, tryAction: nil, since: 2),
            TourPage(id: "layout4", symbol: "rectangle.3.group", tint: .blue,
                     title: "Make the notch yours",
                     text: "Reorder the music, calendar and mirror modules and the tabs, save presets, and pin the things you reach for. Search finds files, clipboard, lyrics and commands in one place: type @ to pick a source, # for tags, > for commands.",
                     tryTitle: nil, tryAction: nil, since: 4),
            TourPage(id: "feel4", symbol: "hand.tap.fill", tint: .teal,
                     title: "It feels like something",
                     text: "Soft haptics and quiet sounds when the notch opens, a file lands or something is copied, and springy, fluid motion. Five more visualizer styles, and the cover now cross-fades between tracks. Every feature has a switch under Features, with a short recommended set on by default.",
                     tryTitle: nil, tryAction: nil, since: 4),
            TourPage(id: "extras4", symbol: "sparkles.rectangle.stack.fill", tint: .mint,
                     title: "Little extras, all optional",
                     text: "Eye-break reminders, QR codes, a message to your own iPhone, night dimming, a screen that dims when you walk away and brightens as you return, and a Watch remote for what's playing. Diagnostics shows which permissions are missing and takes you to fix them.",
                     tryTitle: "Try an eye break", tryAction: { EyeBreakManager.shared.preview() }, since: 4),
        ]
    }

    var body: some View {
        let pages = pages
        let page = pages[min(index, pages.count - 1)]
        VStack(spacing: 18) {
            Spacer(minLength: 12)

            if sinceVersion > 0 {
                Text("What's new")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(Color.effectiveAccent)
            }

            if page.showsBuddy {
                BuddyPreview(height: 32)
                    .frame(width: 280)
                    .transition(.opacity)
            } else if let preview = page.preview {
                preview
                    .frame(height: 100)
                    .id(page.id)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                Image(systemName: page.symbol)
                    .font(.system(size: 62))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(page.tint)
                    .frame(height: 100)
                    .id(page.id)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }

            Text(page.title)
                .font(.title)
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)

            Text(page.text)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .fixedSize(horizontal: false, vertical: true)

            if let tryTitle = page.tryTitle, let action = page.tryAction {
                Button(action: action) {
                    Label(tryTitle, systemImage: "play.fill")
                }
                .controlSize(.large)
            }

            Spacer()

            HStack(spacing: 7) {
                ForEach(pages.indices, id: \.self) { i in
                    Circle()
                        .fill(i == index ? Color.effectiveAccent : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                }
            }

            HStack {
                Button("Back") { withAnimation(.smooth) { index = max(0, index - 1) } }
                    .opacity(index == 0 ? 0 : 1)
                    .disabled(index == 0)
                Spacer()
                Button("Skip", action: finish)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .opacity(index == pages.count - 1 ? 0 : 1)
                Spacer()
                if index == pages.count - 1 {
                    Button("Done", action: finish)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Next") { withAnimation(.smooth) { index += 1 } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            VisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        )
        .animation(.smooth, value: index)
    }

    private func finish() {
        Defaults[.featureTourSeen] = FeatureTour.version
        onDone()
    }
}
