//
//  OTPCodeCopier.swift
//  boringNotch
//
//  When a notification carries a one-time verification code, put the code on
//  the clipboard so it can be pasted straight away, and clear it again after a
//  while if nothing else was copied in the meantime. The code goes on the
//  pasteboard marked as concealed, so the clipboard history (and password
//  managers that honour the convention) never record it.
//

import AppKit
import Defaults
import Foundation

extension SystemNotification {
    /// The verification code in the text, if it has one.
    var otpCode: String? {
        let text = [title, subtitle, body].compactMap { $0 }.joined(separator: "\n")
        return text.isEmpty ? nil : OTPDetector.detect(in: text)
    }
}

@MainActor
final class OTPCodeCopier: ObservableObject {
    static let shared = OTPCodeCopier()

    /// Notification IDs whose code is currently on the clipboard (drives the chip's "Copied").
    @Published private(set) var copiedIDs: Set<String> = []

    private var handled: Set<String> = []
    private var clearTask: Task<Void, Never>?

    private init() {}

    /// "482910" → "482 910" for reading; other lengths are left alone.
    nonisolated static func display(_ code: String) -> String {
        guard code.count == 6, code.allSatisfy(\.isNumber) else { return code }
        return code.prefix(3) + " " + code.suffix(3)
    }

    /// Copies the code once per notification. Returns the code when it was copied.
    @discardableResult
    func handle(_ notification: SystemNotification) -> String? {
        guard Defaults[.notificationCopyCodes], let code = notification.otpCode,
              handled.insert(notification.id).inserted else { return nil }
        copy(code)
        copiedIDs.insert(notification.id)
        // The chip is gone with the banner; forget the flag a little later.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30))
            self?.copiedIDs.remove(notification.id)
        }
        if handled.count > 200 { handled.removeAll() }
        return code
    }

    private func copy(_ code: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
        pasteboard.setString(code, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)

        clearTask?.cancel()
        let seconds = Defaults[.notificationCodeClearSeconds]
        guard seconds > 0 else { return }
        let change = pasteboard.changeCount
        clearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Double(seconds)))
            // Only if the code is still what's there.
            guard !Task.isCancelled, NSPasteboard.general.changeCount == change else { return }
            NSPasteboard.general.clearContents()
        }
    }
}
