//
//  LowPowerModeControl.swift
//  boringNotch
//
//  macOS has no public API to switch Low Power Mode. The only way is `pmset`, which
//  needs an administrator, so the toggle asks for your password (or Touch ID) each
//  time, like System Settings would. It runs in the helper because the app is sandboxed. The current state is read from
//  ProcessInfo, which is public.
//

import Foundation

enum LowPowerModeControl {
    /// The shell command that sets the mode. Pure, so it is tested.
    static func command(enable: Bool) -> String { "/usr/bin/pmset -a lowpowermode \(enable ? 1 : 0)" }

    enum Outcome: Equatable { case changed, cancelled, failed(String) }

    /// Runs the change through the helper (the app itself is sandboxed). A cancelled password prompt is not an error.
    static func set(enabled: Bool) async -> Outcome {
        let prompt = enabled
            ? String(localized: "Boring Notch wants to turn on Low Power Mode.")
            : String(localized: "Boring Notch wants to turn off Low Power Mode.")
        return await XPCHelperClient.shared.setLowPowerMode(enabled: enabled, prompt: prompt)
    }
}
