//
//  HelperScripts.swift
//  Shared by the app and its helper
//
//  The AppleScript the unsandboxed helper runs on the app's behalf. The app is
//  sandboxed and may only script Music and Spotify, so anything that needs an
//  administrator or another app (Messages) goes through the helper. Building the
//  text lives here, shared and tested, so a message can't break out of its quotes.
//

import Foundation

/// The only key presses and screen actions the helper will perform for the Watch. A fixed list, so nothing a
/// remote sends can type arbitrary keys.
enum WatchKeyAction: String, CaseIterable {
    case slideNext, slidePrevious, lockScreen, sleepDisplay

    /// Virtual key code, or nil for actions that aren't a key press.
    var keyCode: UInt16? {
        switch self {
        case .slideNext: 124      // right arrow
        case .slidePrevious: 123  // left arrow
        case .lockScreen: 12      // Q, with control and command
        case .sleepDisplay: nil
        }
    }

    var usesControlAndCommand: Bool { self == .lockScreen }
}

enum HelperScripts {
    /// A string as an AppleScript literal, quotes included.
    static func quote(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
        return "\"" + escaped + "\""
    }

    static func lowPowerMode(enable: Bool, prompt: String) -> String {
        "do shell script \"/usr/bin/pmset -a lowpowermode \(enable ? 1 : 0)\" with prompt \(quote(prompt)) with administrator privileges"
    }

    /// Sends an iMessage (or SMS through the iPhone) to one phone number or Apple ID email.
    static func sendMessage(_ text: String, to recipient: String) -> String {
        """
        tell application "Messages"
            set targetService to 1st service whose service type = iMessage
            set targetBuddy to buddy \(quote(recipient)) of targetService
            send \(quote(text)) to targetBuddy
        end tell
        """
    }

    /// A valid recipient is a phone number (digits, optional +) or an email address.
    static func isValidRecipient(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.range(of: #"^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        let digits = t.filter(\.isNumber).count
        return t.range(of: #"^\+?[0-9 ()\-.]+$"#, options: .regularExpression) != nil && (7...15).contains(digits)
    }
}
