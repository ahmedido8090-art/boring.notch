//
//  NotchBreathing.swift
//  boringNotch
//
//  The beat signal shared with the notch, and the modifier that makes the notch swell with it.
//

import AppKit
import Defaults
import SwiftUI

/// Beat signal shared with the notch so it can "breathe". Written by the visualizer each
/// frame on the main thread, read by `NotchBreathing`.
final class NotchPulse: @unchecked Sendable {
    static let shared = NotchPulse()
    /// Smoothed 0…1 beat, already scaled by volume.
    var breath: Float = 0
    /// Set when a notification drop lands; the engine turns it into one extra beat.
    var kickPending = false
    /// Detected tempo in bpm (0 = unknown), for the edge glow's mood.
    var bpm: Float = 0
    /// 0…1, spikes when a drop lands.
    var drop: Float = 0
    /// When the last notification landed; the edge glow flashes briefly after it.
    var notificationFlashAt = Date.distantPast
}

/// Gently grows the notch on strong beats while the visualizer is showing.
///
/// Nothing inside the notch is scaled (that squashed the content and corners). Instead a
/// black copy of the notch shape behind it grows a few points, which reads as the notch
/// itself swelling while its content and corner radii stay exactly as they are.
struct NotchBreathing<S: Shape>: ViewModifier {
    let active: Bool
    let shape: S

    /// Maximum growth in points at a full-strength beat.
    /// Sideways growth only shows on light menu bars (a dark one hides it), so the bottom
    /// edge dropping carries most of the effect.
    static var maxSideGrowth: CGFloat { 4 }
    static var maxBottomGrowth: CGFloat { 4.5 }

    func body(content: Content) -> some View {
        content.background(alignment: .top) {
            if active {
                TimelineView(.animation(minimumInterval: PerformanceGovernor.shared.frameInterval)) { _ in
                    let b = CGFloat(NotchPulse.shared.breath)
                    shape
                        .fill(.black)
                        .padding(.horizontal, -Self.maxSideGrowth * b)
                        .padding(.bottom, -Self.maxBottomGrowth * b)
                }
                .allowsHitTesting(false)
            }
        }
    }
}
