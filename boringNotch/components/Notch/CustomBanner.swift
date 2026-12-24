//
//  CustomBanner.swift
//  boringNotch
//
//  Pill content and tap actions for the banners that are neither a system
//  notification nor a device: the track-change toast and the daily-task
//  prompts. Also `NotchControl`, the one place non-view code asks the notch
//  to open on a given tab.
//

import AppKit
import Defaults
import SwiftUI

struct CustomBannerContent: View {
    let banner: CustomBanner

    private var accent: Color {
        banner.accent.map { Color(nsColor: $0) } ?? .white
    }

    var body: some View {
        HStack(spacing: 11) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle = banner.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(banner.kind == .track ? 1 : 2)
                }
            }
            Spacer(minLength: 0)
            if banner.kind == .tasksPlan || banner.kind == .tasksReview {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private var leading: some View {
        if let art = banner.artwork {
            Image(nsImage: art)
                .resizable()
                .scaledToFill()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: accent.opacity(0.5), radius: 6)
        } else {
            ZStack {
                Circle().fill(accent.opacity(banner.kind == .track ? 0.18 : 0.14))
                Image(systemName: banner.symbol)
                    .font(.system(size: 19))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(banner.kind == .track ? accent : (banner.kind == .tasksDone ? .green : (banner.kind == .wellbeing ? .mint : (banner.kind == .message ? .cyan : .orange))))
            }
            .frame(width: 38, height: 38)
        }
    }
}

@MainActor
enum CustomBannerActions {
    static func perform(_ banner: CustomBanner) {
        switch banner.kind {
        case .track, .tasksDone, .wellbeing, .message:
            break
        case .tasksPlan, .tasksReview:
            TaskManager.shared.openPrompt()
        }
    }
}

extension CustomBannerActions {
    /// A sample track toast using whatever is playing (or a placeholder).
    static func previewTrackToast() {
        let music = MusicManager.shared
        let hasArt = !music.songTitle.isEmpty && !music.usingAppIconForArtwork
        let banner = CustomBanner(
            kind: .track,
            title: music.songTitle.isEmpty ? String(localized: "Your next song") : music.songTitle,
            subtitle: music.artistName.isEmpty ? String(localized: "Appears like this") : music.artistName,
            symbol: "music.note",
            artwork: hasArt ? music.albumArt : nil,
            accent: music.vibrantColor ?? .systemPink
        )
        var drop = NotchBanner(
            id: "track-toast",
            content: .custom(banner),
            priority: .low,
            duration: Defaults[.trackChangeToastDuration],
            requeueIfPreempted: false
        )
        drop.silent = true
        NotchBannerCenter.shared.submit(drop)
    }
}

/// Opens the notch from outside the view tree.
@MainActor
enum NotchControl {
    weak static var manager: NotchWindowManager?

    /// The view model of the screen the pointer is on (or the primary one).
    static func currentViewModel() -> BoringViewModel? {
        guard let manager else { return nil }
        let pointer = NSEvent.mouseLocation
        for screen in NSScreen.screens where screen.frame.contains(pointer) {
            if let uuid = screen.displayUUID, let vm = manager.viewModels[uuid] { return vm }
        }
        return manager.primaryViewModel
    }

    static func open(tab: NotchViews) {
        guard let vm = currentViewModel() else { return }
        BoringViewCoordinator.shared.currentView = tab
        guard vm.notchState != .open else { return }
        // Opening in the same frame the banner is dismissed made two shape
        // animations fight (the closed-content change and the open spring),
        // and the notch sometimes settled with square corners. Let the
        // dismissal land first, then open exactly like a hover does.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard vm.notchState != .open else { return }
            withAnimation(StandardAnimations.interactive) { _ = vm.open() }
        }
    }
}
