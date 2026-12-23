//
//  ShortcutConstants.swift
//  boringNotch
//
//  Created by Richard Kunkli on 16/08/2024.
//

import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let toggleSneakPeek = Self("toggleSneakPeek", initial: .init(.h, modifiers: [.command, .shift]))
    static let quickAddTask = Self("quickAddTask", initial: .init(.t, modifiers: [.control, .option]))
    /// Quick-paste slots 1…9 for the clipboard history.
    static let clipboardPaste: [Self] = {
        let digits: [KeyboardShortcuts.Key] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine]
        return digits.enumerated().map { index, key in
            Self("clipboardPaste\(index + 1)", initial: .init(key, modifiers: [.control, .option]))
        }
    }()
    static let toggleNotchOpen = Self("toggleNotchOpen", initial: .init(.i, modifiers: [.command, .shift]))
}
