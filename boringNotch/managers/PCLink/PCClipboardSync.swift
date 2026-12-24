//
//  PCClipboardSync.swift
//  boringNotch
//
//  Shares copied text with the PC, both ways. Only text, only up to 100,000 characters, and never what a password
//  manager marks as secret. A copy that arrived from the PC is not sent back.
//

import AppKit
import Defaults
import Foundation

@MainActor
final class PCClipboardSync {
    static let shared = PCClipboardSync()
    private var timer: Timer?
    private var lastCount = NSPasteboard.general.changeCount
    static let maxLength = 100_000

    static func install() {
        PCLinkClient.shared.onMessage(.clipboard) { payload in
            guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], let text = json["text"] as? String else { return }
            DispatchQueue.main.async { shared.received(text) }
        }
        PCLinkClient.shared.onMessage(.power) { payload in
            guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], let action = json["action"] as? String else { return }
            Task { @MainActor in PCPower.runOnThisMac(action) }
        }
        PCLinkClient.shared.onConnect { DispatchQueue.main.async { shared.start() } }
        PCLinkClient.shared.onDisconnect { DispatchQueue.main.async { shared.stop() } }
    }

    func start() {
        stop()
        lastCount = NSPasteboard.general.changeCount  // what was copied before connecting stays private
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in
            Task { @MainActor in PCClipboardSync.shared.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let board = NSPasteboard.general
        guard board.changeCount != lastCount else { return }
        lastCount = board.changeCount
        guard Defaults[.pcLinkShareClipboard], !Defaults[.pcLinkPaused] else { return }
        let types = Set((board.types ?? []).map(\.rawValue))
        // Password managers mark what they copy so clipboard tools leave it alone: so do we.
        guard types.isDisjoint(with: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"]),
              let text = board.string(forType: .string), !text.isEmpty, text.count <= Self.maxLength else { return }
        PCLinkClient.shared.sendJSON(.clipboard, ["text": text])
    }

    private func received(_ text: String) {
        guard Defaults[.pcLinkShareClipboard], !Defaults[.pcLinkPaused], text.count <= Self.maxLength else { return }
        let board = NSPasteboard.general
        guard board.string(forType: .string) != text else { return }
        board.clearContents()
        board.setString(text, forType: .string)
        lastCount = board.changeCount  // so it isn't sent straight back
    }
}

/// Power commands, in both directions.
enum PCPower {
    enum Action: String, CaseIterable { case sleep, restart, shutdown, lock }

    /// Asks the PC to do it (the PC's companion does the real work).
    static func sendToPC(_ action: Action) {
        PCLinkClient.shared.sendJSON(.power, ["action": action.rawValue])
    }

    /// The PC asked this Mac to do it.
    @MainActor
    static func runOnThisMac(_ action: String) {
        guard Defaults[.pcLinkAllowControlMac], !Defaults[.pcLinkPaused], Action(rawValue: action) != nil else { return }
        Task { _ = await XPCHelperClient.shared.performPCPower(action) }
    }
}

extension Defaults.Keys {
    static let pcLinkShareClipboard = Key<Bool>("pcLinkShareClipboard", default: true)
}
