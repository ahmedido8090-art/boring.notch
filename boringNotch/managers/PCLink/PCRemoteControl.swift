//
//  PCRemoteControl.swift
//  boringNotch
//
//  Control in both directions. Here: the PC's mouse and keyboard, arriving over the link, are posted on this Mac
//  through the helper (which holds the Accessibility permission). The other direction lives in the screen viewer.
//

import Defaults
import Foundation

final class PCRemoteControl: @unchecked Sendable {
    static let shared = PCRemoteControl()
    private let queue = DispatchQueue(label: "boringNotch.pclink.input", qos: .userInteractive)
    private var modifiers = RemoteInput.ModifierState()

    static func install() {
        PCLinkClient.shared.onMessage(.input) { payload in shared.receive(payload) }
        PCLinkClient.shared.onDisconnect { shared.releaseEverything() }
    }

    private func receive(_ payload: Data) {
        guard !Defaults[.pcLinkPaused], Defaults[.pcLinkAllowControlMac],
              let events = try? JSONDecoder().decode([PCLink.InputEvent].self, from: payload), events.count <= 400 else { return }
        queue.async { [self] in
            var out: [RemoteInput.HelperEvent] = []
            for event in events { out += RemoteInput.helperEvents(from: event, modifiers: &modifiers) }
            if !out.isEmpty { XPCHelperClient.shared.postRemoteInput(out) }
        }
    }

    /// If the link drops mid-keypress, nothing should stay held down on this Mac.
    func releaseEverything() {
        queue.async { [self] in
            let out = RemoteInput.helperEvents(from: .init(action: .release), modifiers: &modifiers)
            XPCHelperClient.shared.postRemoteInput(out)
        }
    }
}

extension Defaults.Keys {
    /// Whether the PC may move this Mac's mouse and type on it.
    static let pcLinkAllowControlMac = Key<Bool>("pcLinkAllowControlMac", default: true)
    /// Whether this Mac may move the PC's mouse and type on it.
    static let pcLinkControlPC = Key<Bool>("pcLinkControlPC", default: true)
}
