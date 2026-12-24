//
//  RemoteInput.swift
//  Shared
//
//  Keys travel between a Mac and a PC by name, not by code, since the two keyboards number their keys differently.
//  The names for the modifiers say what they do rather than what they are called:
//    primary   = Control on Windows, Command on a Mac (the shortcut key, so Ctrl+C on the PC is Cmd+C on the Mac)
//    secondary = the Windows key, or Control on a Mac
//    alt       = Alt, or Option
//    shift
//

import Foundation

enum RemoteInput {
    /// Name -> macOS virtual key code.
    static let macCodes: [String: Int] = {
        var table: [String: Int] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
            "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
            "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "enter": 36, "l": 37, "j": 38, "'": 39,
            "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50,
            "backspace": 51, "escape": 53, "primary": 55, "shift": 56, "capslock": 57, "alt": 58, "secondary": 59,
            "f5": 96, "f6": 97, "f7": 98, "f3": 99, "f8": 100, "f9": 101, "f11": 103, "f10": 109, "f12": 111, "f4": 118, "f2": 120, "f1": 122,
            "home": 115, "pageup": 116, "delete": 117, "end": 119, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
        ]
        table["numenter"] = 76
        return table
    }()

    private static let namesByMacCode: [Int: String] = {
        var out: [Int: String] = [:]
        for (name, code) in macCodes { out[code] = name }
        // The right-hand modifiers mean the same as the left ones.
        out[54] = "primary"; out[60] = "shift"; out[61] = "alt"; out[62] = "secondary"
        return out
    }()

    static func name(forMacCode code: Int) -> String? { namesByMacCode[code] }
    static func macCode(forName name: String) -> Int? { macCodes[name.lowercased()] }

    /// CGEventFlags raw values for the modifiers, as the Mac sees them.
    static let shiftFlag: UInt64 = 0x20000, controlFlag: UInt64 = 0x40000, optionFlag: UInt64 = 0x80000, commandFlag: UInt64 = 0x100000

    static func macFlag(forModifier name: String) -> UInt64? {
        switch name {
        case "shift": shiftFlag
        case "primary": commandFlag
        case "alt": optionFlag
        case "secondary": controlFlag
        default: nil
        }
    }

    /// Keeps track of which modifiers are held, so each key event posted on the Mac carries the right flags.
    struct ModifierState: Equatable {
        private(set) var flags: UInt64 = 0

        mutating func update(name: String, pressed: Bool) {
            guard let flag = RemoteInput.macFlag(forModifier: name) else { return }
            if pressed { flags |= flag } else { flags &= ~flag }
        }

        mutating func reset() { flags = 0 }
    }

    /// One event for the Mac's helper to post. Positions are 0...1 of the display, so they work at any size.
    struct HelperEvent: Codable, Equatable {
        /// "m" move, "b" button, "s" scroll, "k" key.
        var k: String
        var x: Double?
        var y: Double?
        var b: Int?
        var d: Bool?
        var dx: Double?
        var dy: Double?
        var c: Int?
        var f: UInt64?
    }

    /// Turns what the PC sent into what the helper should post. Unknown keys and nonsense are dropped.
    static func helperEvents(from event: PCLink.InputEvent, modifiers: inout ModifierState) -> [HelperEvent] {
        func unit(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } }
        switch event.action {
        case .move:
            guard let x = unit(event.x), let y = unit(event.y) else { return [] }
            return [HelperEvent(k: "m", x: x, y: y)]
        case .down, .up:
            guard let x = unit(event.x), let y = unit(event.y) else { return [] }
            return [HelperEvent(k: "b", x: x, y: y, b: min(2, max(0, event.button ?? 0)), d: event.action == .down)]
        case .scroll:
            guard let dx = event.dx, let dy = event.dy, dx.isFinite, dy.isFinite else { return [] }
            return [HelperEvent(k: "s", dx: max(-100, min(100, dx)), dy: max(-100, min(100, dy)))]
        case .key:
            guard let name = event.key, let code = macCode(forName: name) else { return [] }
            let pressed = event.pressed ?? true
            modifiers.update(name: name, pressed: pressed)
            return [HelperEvent(k: "k", d: pressed, c: code, f: modifiers.flags)]
        case .release:
            // Let go of everything that might be held down.
            var out: [HelperEvent] = []
            for name in ["shift", "primary", "alt", "secondary"] where (macFlag(forModifier: name).map { modifiers.flags & $0 != 0 } ?? false) {
                out.append(HelperEvent(k: "k", d: false, c: macCode(forName: name), f: 0))
            }
            modifiers.reset()
            for button in 0...2 { out.append(HelperEvent(k: "b", x: nil, y: nil, b: button, d: false)) }
            return out
        }
    }
}
