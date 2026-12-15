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
    static let version = 1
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
}

struct FeatureTourView: View {
    let onDone: () -> Void
    @State private var index = 0

    private var pages: [TourPage] {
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
        ]
    }

    var body: some View {
        let pages = pages
        let page = pages[min(index, pages.count - 1)]
        VStack(spacing: 18) {
            Spacer(minLength: 12)

            if page.showsBuddy {
                BuddyPreview(height: 32)
                    .frame(width: 280)
                    .transition(.opacity)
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
