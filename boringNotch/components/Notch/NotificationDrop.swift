//
//  NotificationDrop.swift
//  boringNotch
//
//  Samsung-style banner (notification or device): a blob of the notch's own black bulges out of
//  the bottom edge like a water drop, pinches off into a pill, wobbles, and
//  then shows the notification. Dismissal sucks it back up into the notch.
//

import Defaults
import SwiftUI

/// The liquid itself. Shapes are drawn into a blurred layer and alpha-
/// thresholded, so nearby shapes fuse (metaballs). `progress` is animated by
/// the caller with a spring — values above 1 produce the jelly overshoot.
private struct GooDrop: View, Animatable {
    var progress: CGFloat
    let pillSize: CGSize
    let anchorWidth: CGFloat
    /// Distance from the notch edge to the settled pill's top.
    let gap: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let p = progress
            let clamped = min(max(p, 0), 1)
            let midX = size.width / 2

            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 7))

            context.drawLayer { layer in
                // Anchor: a strip hugging the notch's bottom edge so the drop
                // always starts attached to it.
                let anchor = CGRect(x: midX - anchorWidth / 2, y: -12, width: anchorWidth, height: 14)
                layer.fill(Path(roundedRect: anchor, cornerRadius: 7), with: .color(.black))

                // Blob: small round bead -> full pill. Width lags height a
                // little so it reads as a drop first, a card second.
                let heightT = p
                let widthT = min(max((p - 0.15) / 0.85, 0), 1.15)
                let w = 16 + (pillSize.width - 16) * widthT
                let h = 16 + (pillSize.height - 16) * heightT
                // Centre travels from inside the notch's anchor strip (p = 0)
                // to the settled pill position (p = 1), so on retract the blob
                // always moves up into the notch instead of floating away.
                let centerY = clamped * (gap + h / 2) - (1 - clamped) * 2
                let blob = CGRect(x: midX - w / 2, y: centerY - h / 2, width: w, height: h)
                layer.fill(
                    Path(roundedRect: blob, cornerRadius: min(h, w) / 2 * (0.62 + 0.38 * (1 - clamped)) + 4 * clamped),
                    with: .color(.black)
                )

                // Neck: a thin stem that stretches while the bead falls and
                // thins out to nothing as the pill settles.
                let neckWidth = max(0, 22 * (1 - clamped * clamped))
                if neckWidth > 0.5 {
                    let neck = CGRect(x: midX - neckWidth / 2, y: 0, width: neckWidth, height: max(0, blob.minY + 6))
                    layer.fill(Path(roundedRect: neck, cornerRadius: neckWidth / 2), with: .color(.black))
                }
            }
        }
        .frame(width: pillSize.width + 60, height: pillSize.height + gap + 40)
    }
}

/// Mounted whenever the notch is closed; renders whatever banner the
/// NotchBannerCenter has on top and owns the drop's lifetime so it can play
/// the retract animation after the center has already cleared the banner.
struct NotificationDropHost: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var center = NotchBannerCenter.shared
    @ObservedObject private var manager = SystemNotificationManager.shared
    @Default(.notificationAnimationSpeed) private var speed
    @Default(.notificationTint) private var tintEnabled
    @Default(.notificationSound) private var soundEnabled
    @Default(.deviceChime) private var deviceChime
    @Default(.notificationHaptic) private var hapticEnabled
    @Default(.notificationMusicInterplay) private var musicInterplay
    @Default(.notificationDrop) private var dropForNotifications
    @Default(.notificationRipple) private var rippleEnabled
    @ObservedObject private var codes = OTPCodeCopier.shared
    @State private var rippleStart: Date?
    @State private var rippleStyle = RippleStyle.forApp(nil)

    @State private var displayed: NotchBanner?
    @State private var progress: CGFloat = 0
    @State private var contentVisible = false
    @State private var retracting = false
    @State private var removeTask: Task<Void, Never>?
    @State private var landTask: Task<Void, Never>?
    @State private var tint: Color?
    @State private var revealed = false
    @ObservedObject private var interaction = BannerInteraction.shared
    @State private var window: NSWindow?
    @State private var hostFrame: CGRect = .zero

    static let pillSize = CGSize(width: 340, height: 68)
    /// Breathing room between the notch and the pill.
    static let baseGap: CGFloat = 17
    /// Distance from the notch edge to the pill; `clearance` is whatever else
    /// hangs under the notch (the visualizer bars) that the pill must clear.
    let clearance: CGFloat
    private var gap: CGFloat { Self.baseGap + clearance }
    /// Space the overlay must reserve below the notch's bottom edge.
    static func reservedHeight(clearance: CGFloat) -> CGFloat { pillSize.height + baseGap + clearance + 20 }

    /// Scales a duration by the user's speed setting.
    private func t(_ seconds: Double) -> Double { seconds / max(speed, 0.25) }

    /// 0…1 — how far a dismiss swipe has pulled the pill toward the notch.
    private var pull: CGFloat { min(interaction.swipeRaw / BannerInteraction.release, 1) }

    /// Notifications only drop when the drop style is on; device banners
    /// always do (they have no other presentation).
    private var wanted: NotchBanner? {
        guard let banner = center.active else { return nil }
        return banner.alwaysDrops || dropForNotifications ? banner : nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let banner = displayed {
                if tintEnabled, let tint {
                    // Soft glow in the app's colour, behind the liquid.
                    RoundedRectangle(cornerRadius: 30)
                        .fill(tint)
                        .frame(width: Self.pillSize.width - 20, height: Self.pillSize.height - 16)
                        .blur(radius: 18)
                        .opacity(0.45 * Double(min(max(progress, 0), 1)) * Double(1 - pull))
                        .offset(y: gap + 8)
                        .allowsHitTesting(false)
                }

                if rippleEnabled, let rippleStart, !retracting {
                    // Centred on the settled pill, behind the liquid.
                    NotificationRippleView(
                        style: rippleStyle, color: tint ?? .white, pillSize: Self.pillSize, start: rippleStart
                    )
                    .frame(width: Self.pillSize.width + 2 * NotificationRippleView.reach,
                           height: Self.pillSize.height + 2 * NotificationRippleView.reach)
                    .offset(y: gap - NotificationRippleView.reach)
                    .id(rippleStart)
                }

                GooDrop(
                    progress: progress * (1 - 0.18 * pull),
                    pillSize: Self.pillSize,
                    anchorWidth: max(40, vm.closedNotchSize.width - 20),
                    gap: gap
                )
                .allowsHitTesting(false)

                pillContent(banner)
                    .frame(width: Self.pillSize.width, height: Self.pillSize.height)
                    .background {
                        if tintEnabled, let tint {
                            RoundedRectangle(cornerRadius: 26)
                                .stroke(tint.opacity(0.6), lineWidth: 1.2)
                        }
                    }
                    .scaleEffect(contentVisible ? 1 - 0.1 * pull : 0.85, anchor: .top)
                    .opacity(contentVisible ? 1 - 0.6 * Double(pull) : 0)
                    .offset(y: gap - 5 * pull)
                    .contentShape(RoundedRectangle(cornerRadius: 30))
                    // Hover, tap and swipes come from BannerHitPanel.
                    .allowsHitTesting(false)
            }
        }
        .frame(width: Self.pillSize.width + 60, height: Self.reservedHeight(clearance: clearance), alignment: .top)
        .background(BannerWindowReader { window = $0; syncHitPanel() })
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            hostFrame = frame
            syncHitPanel()
        }
        .onChange(of: wanted) { _, new in
            if let new { present(new) } else { retract() }
        }
        .onChange(of: clearance) { _, _ in syncHitPanel() }
        .onChange(of: interaction.hovering) { _, inside in
            if inside, displayed?.hidden == true {
                withAnimation(.easeOut(duration: 0.25)) { revealed = true }
            }
        }
        .onChange(of: interaction.tapCount) { _, _ in
            if let banner = displayed, !retracting { activate(banner) }
        }
        .onAppear {
            if let current = wanted { present(current) }
        }
        .onDisappear {
            BannerHitPanel.shared.hide()
            interaction.reset()
        }
    }

    @ViewBuilder
    private func pillContent(_ banner: NotchBanner) -> some View {
        switch banner.content {
        case .notification(let n):
            notificationContent(n, hidden: banner.hidden)
        case .device(let device):
            DeviceBannerContent(device: device)
        case .custom(let custom):
            CustomBannerContent(banner: custom)
        }
    }

    @ViewBuilder
    private func notificationContent(_ n: SystemNotification, hidden: Bool) -> some View {
        let showText = !hidden || revealed
        HStack(spacing: 11) {
            NotificationSourceIcon(bundleID: n.bundleID, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                if showText {
                    Text(n.title ?? n.appName ?? "Notification")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let code = n.otpCode, Defaults[.notificationCopyCodes] {
                        CodeChip(code: code, copied: codes.copiedIDs.contains(n.id))
                    } else if let line = n.body ?? n.subtitle {
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(2)
                            .privacyShielded()
                    } else if let app = n.appName, n.title != nil {
                        Text(app)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                } else {
                    Text(n.appName ?? "Notification")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Label("New notification", systemImage: "eye.slash")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    /// Keeps the event-catching panel exactly over the settled pill.
    private func syncHitPanel() {
        guard let window, displayed != nil, !retracting, hostFrame != .zero else {
            BannerHitPanel.shared.hide()
            return
        }
        let rect = CGRect(
            x: hostFrame.midX - Self.pillSize.width / 2,
            y: hostFrame.minY + gap,
            width: Self.pillSize.width,
            height: Self.pillSize.height
        )
        BannerHitPanel.shared.show(over: window, rect: rect)
    }

    // MARK: Lifecycle

    private func present(_ banner: NotchBanner) {
        removeTask?.cancel()
        landTask?.cancel()
        let sameBanner = displayed?.id == banner.id && !retracting
        let isNew = displayed == nil || retracting
        retracting = false
        displayed = banner

        // Updated in place (a battery level arriving): swap the content, no
        // re-drop, no second haptic.
        if sameBanner { return }
        syncHitPanel()

        revealed = false
        interaction.resetSwipe()
        tint = nil
        if let accent = banner.custom?.accent {
            tint = Color(nsColor: accent)
        } else if let bundleID = banner.notification?.bundleID {
            Task {
                let color = await NotificationTint.color(for: bundleID)
                guard displayed?.id == banner.id else { return }
                withAnimation(.easeOut(duration: 0.3)) { tint = color }
            }
        }
        if isNew {
            progress = 0
            contentVisible = false
            // Let one frame render at progress 0 so the spring has a start.
            DispatchQueue.main.async {
                withAnimation(.spring(response: t(0.95), dampingFraction: 0.52)) { progress = 1 }
                withAnimation(.easeOut(duration: t(0.35)).delay(t(0.45))) { contentVisible = true }
            }
        } else {
            // Replacement while visible: a small jiggle instead of a re-drop.
            withAnimation(.spring(response: t(0.42), dampingFraction: 0.45)) { progress = 1.08 }
            withAnimation(.spring(response: t(0.55), dampingFraction: 0.6).delay(t(0.16))) { progress = 1 }
        }
        // The moment the blob reaches full size: haptic, sound, music kick.
        let silent = banner.silent
        landTask = Task {
            try? await Task.sleep(for: .seconds(isNew ? t(0.38) : t(0.1)))
            guard !Task.isCancelled else { return }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                rippleStyle = Self.rippleStyle(for: banner)
                rippleStart = Date()
            }
            if !silent {
                if hapticEnabled {
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                }
                if case .device(let device) = banner.content, deviceChime {
                    DeviceChime.play(for: device)
                } else if soundEnabled, let sound = NSSound(named: "Pop") {
                    sound.volume = 0.35
                    sound.play()
                }
            }
            if musicInterplay {
                NotchPulse.shared.kickPending = true
                NotchPulse.shared.notificationFlashAt = Date()
            }
        }
    }

    private static func rippleStyle(for banner: NotchBanner) -> RippleStyle {
        switch banner.content {
        case .notification(let n): RippleStyle.forApp(n.bundleID)
        case .device: RippleStyle(shape: .rings, count: 3, duration: 1.2, amplitude: 0)
        case .custom: RippleStyle(shape: .pulse, count: 1, duration: 1.5, amplitude: 0)
        }
    }

    private func retract() {
        guard displayed != nil else { return }
        landTask?.cancel()
        rippleStart = nil
        retracting = true
        BannerHitPanel.shared.hide()
        withAnimation(.easeOut(duration: t(0.22))) { contentVisible = false }
        withAnimation(.timingCurve(0.5, 0, 0.9, 0.4, duration: t(0.65)).delay(t(0.12))) { progress = 0 }
        removeTask?.cancel()
        removeTask = Task {
            try? await Task.sleep(for: .seconds(t(0.85)))
            guard !Task.isCancelled else { return }
            displayed = nil
            retracting = false
            interaction.reset()
        }
    }

    private func activate(_ banner: NotchBanner) {
        if case .device(let device) = banner.content {
            // A device banner's tap is a shortcut to the sound-output menu (and Find My).
            center.dismiss(id: banner.id)
            DeviceOutputMenu.show(for: device)
            return
        }
        if let custom = banner.custom {
            center.dismiss(id: banner.id)
            CustomBannerActions.perform(custom)
            return
        }
        guard let notification = banner.notification else {
            center.dismiss(id: banner.id)
            return
        }
        Task {
            guard await manager.open(notification) else { return }
            center.dismiss(id: banner.id)
        }
    }
}


/// The verification code, ready to paste: "482 910 · Copied".
private struct CodeChip: View {
    let code: String
    let copied: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(OTPCodeCopier.display(code))
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .font(.system(size: 11))
                .foregroundStyle(copied ? Color.green : .white.opacity(0.7))
            Text(copied ? "Copied" : "Code")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule().fill(.white.opacity(0.14)))
        .animation(.smooth(duration: 0.2), value: copied)
    }
}
