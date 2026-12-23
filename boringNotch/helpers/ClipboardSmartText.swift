//
//  ClipboardSmartText.swift
//  boringNotch
//
//  What a piece of copied text *is* (link, colour, JSON…) and the one-tap
//  clean-ups that make sense for it. Pure functions, no UI.
//

import AppKit
import Foundation

enum ClipSmartType: String, Equatable {
    case url, email, phone, color, json, code, plain

    var symbol: String {
        switch self {
        case .url: "link"
        case .email: "envelope"
        case .phone: "phone"
        case .color: "paintpalette"
        case .json: "curlybraces"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .plain: "text.alignleft"
        }
    }

    static func detect(_ raw: String) -> ClipSmartType {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .plain }
        let singleLine = !text.contains("\n")
        if singleLine {
            if ClipSmartText.url(from: text) != nil { return .url }
            if ClipSmartText.color(from: text) != nil { return .color }
            if text.range(of: #"^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$"#, options: [.regularExpression, .caseInsensitive]) != nil { return .email }
            if isPhone(text) { return .phone }
        }
        if (text.hasPrefix("{") || text.hasPrefix("[")), ClipSmartText.jsonObject(text) != nil { return .json }
        if looksLikeCode(text) { return .code }
        return .plain
    }

    private static func isPhone(_ text: String) -> Bool {
        guard text.range(of: #"^\+?[0-9][0-9 ()\-.]{5,}$"#, options: .regularExpression) != nil else { return false }
        let digits = text.filter(\.isNumber).count
        return (7...15).contains(digits)
    }

    private static func looksLikeCode(_ text: String) -> Bool {
        guard text.contains("\n") else { return false }
        let markers = ["{", "}", ";", "=>", "->", "func ", "def ", "class ", "import ", "return ", "</", "();", "const ", "let ", "var "]
        return markers.filter { text.contains($0) }.count >= 3
    }
}

enum ClipTransform: String, CaseIterable, Identifiable {
    case stripFormatting, uppercase, lowercase, titleCase, cleanURL, prettyJSON, minifyJSON
    var id: String { rawValue }

    var title: String {
        switch self {
        case .stripFormatting: String(localized: "Plain text (trim spaces)")
        case .uppercase: String(localized: "UPPERCASE")
        case .lowercase: String(localized: "lowercase")
        case .titleCase: String(localized: "Title Case")
        case .cleanURL: String(localized: "Remove tracking from link")
        case .prettyJSON: String(localized: "Pretty-print JSON")
        case .minifyJSON: String(localized: "Minify JSON")
        }
    }

    static func available(for type: ClipSmartType) -> [ClipTransform] {
        switch type {
        case .url: [.cleanURL, .stripFormatting]
        case .json: [.prettyJSON, .minifyJSON, .stripFormatting]
        case .code, .color, .email, .phone: [.stripFormatting]
        case .plain: [.stripFormatting, .uppercase, .lowercase, .titleCase]
        }
    }

    /// nil when the transform doesn't apply or changes nothing.
    func apply(to text: String) -> String? {
        let result: String?
        switch self {
        case .stripFormatting:
            result = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        case .uppercase: result = text.uppercased()
        case .lowercase: result = text.lowercased()
        case .titleCase: result = text.capitalized
        case .cleanURL: result = ClipSmartText.cleanURL(text)
        case .prettyJSON: result = ClipSmartText.reformatJSON(text, pretty: true)
        case .minifyJSON: result = ClipSmartText.reformatJSON(text, pretty: false)
        }
        return result == text ? nil : result
    }
}

enum ClipSmartText {
    /// Query keys that only exist to track where a click came from.
    static let trackingKeys: Set<String> = [
        "fbclid", "gclid", "dclid", "msclkid", "yclid", "igshid", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "twclid", "wbraid", "gbraid",
    ]
    /// Hosts where `si` is a share-tracking token.
    private static let siHosts = ["youtu.be", "youtube.com", "open.spotify.com", "spotify.link"]

    static func url(from text: String) -> URL? {
        guard !text.contains(" ") else { return nil }
        let candidate = text.hasPrefix("www.") ? "https://" + text : text
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              ["http", "https", "ftp"].contains(scheme), let host = url.host, host.contains(".") || host == "localhost"
        else { return nil }
        return url
    }

    static func cleanURL(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = url(from: trimmed), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = components.host?.lowercased() ?? ""
        let dropSI = siHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        let kept = (components.queryItems ?? []).filter { item in
            let key = item.name.lowercased()
            if key.hasPrefix("utm_") || trackingKeys.contains(key) { return false }
            if key == "si", dropSI { return false }
            return true
        }
        components.queryItems = kept.isEmpty ? nil : kept
        return components.string
    }

    static func jsonObject(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func reformatJSON(_ text: String, pretty: Bool) -> String? {
        guard let object = jsonObject(text), JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// `#RGB`, `#RRGGBB`, `#RRGGBBAA` or `rgb(r, g, b)`.
    static func color(from text: String) -> NSColor? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") {
            var hex = String(t.dropFirst())
            guard hex.allSatisfy(\.isHexDigit) else { return nil }
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
            let hasAlpha = hex.count == 8
            let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
            let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
            let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
            let a = hasAlpha ? Double(value & 0xFF) / 255 : 1
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
        guard t.lowercased().hasPrefix("rgb"),
              let open = t.firstIndex(of: "("), let close = t.lastIndex(of: ")"), open < close else { return nil }
        let parts = t[t.index(after: open)..<close].split(whereSeparator: { ",/ ".contains($0) }).compactMap { Double($0) }
        guard parts.count >= 3, parts.prefix(3).allSatisfy({ (0...255).contains($0) }) else { return nil }
        return NSColor(srgbRed: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255, alpha: parts.count > 3 ? min(max(parts[3], 0), 1) : 1)
    }

    /// Case- and accent-insensitive "contains" over several fields.
    static func matches(_ query: String, in fields: [String?]) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return fields.contains { $0?.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}
