//
//  PrivacyShield.swift
//  boringNotch
//
//  Blurs private content while the proximity guard says you are away from the Mac.
//

import SwiftUI

struct PrivacyShield: ViewModifier {
    @ObservedObject private var guardian = ProximityGuard.shared

    func body(content: Content) -> some View {
        content
            .blur(radius: guardian.isAway ? 9 : 0)
            .allowsHitTesting(!guardian.isAway)
            .overlay {
                if guardian.isAway {
                    Label("Hidden while you're away", systemImage: "lock.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .animation(NotchAccessibility.animation(.easeInOut(duration: 0.25)), value: guardian.isAway)
    }
}

extension View {
    /// Blur and lock this view while you are away from the Mac (if "Proximity privacy" is on).
    func privacyShielded() -> some View { modifier(PrivacyShield()) }
}
