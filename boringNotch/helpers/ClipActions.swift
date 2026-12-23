//
//  ClipActions.swift
//  boringNotch
//
//  What you can *do* with a piece of copied text: call a number, show an address on
//  the map, track a parcel, put a date in the calendar. Detection is pure (the system's
//  data detector plus a few carrier patterns) so it is tested; running an action is one
//  line in the UI.
//

import AppKit
import Foundation

struct ClipAction: Identifiable, Equatable {
    enum Kind: Equatable {
        case open(URL)
        case calendar(start: Date, title: String)
    }

    let id: String
    let title: String
    let symbol: String
    let kind: Kind
}

enum ClipActions {
    /// Tracking number shapes that are specific enough not to be mistaken for anything else.
    /// FedEx's plain 12-digit numbers are left out on purpose: they look like phone numbers.
    static func trackingURL(for text: String) -> (carrier: String, url: URL)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
        func match(_ pattern: String) -> Bool { t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        let encoded = t.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? t
        if match(#"^1Z[0-9A-Z]{16}$"#), let url = URL(string: "https://www.ups.com/track?tracknum=\(encoded)") { return ("UPS", url) }
        if match(#"^9[2-5][0-9]{18,20}$"#), let url = URL(string: "https://tools.usps.com/go/TrackConfirmAction?tLabels=\(encoded)") { return ("USPS", url) }
        if match(#"^[A-Z]{2}[0-9]{9}GB$"#), let url = URL(string: "https://www.royalmail.com/track-your-item#/tracking-results/\(encoded)") { return ("Royal Mail", url) }
        if match(#"^[A-Z]{2}[0-9]{9}[A-Z]{2}$"#), let url = URL(string: "https://parcelsapp.com/en/tracking/\(encoded)") { return ("Postal", url) }
        return nil
    }

    /// Everything that applies, most useful first. Empty for plain text.
    static func detect(_ raw: String, now: Date = Date()) -> [ClipAction] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 400 else { return [] }
        var actions: [ClipAction] = []

        if let (carrier, url) = trackingURL(for: text) {
            actions.append(ClipAction(id: "track", title: String(localized: "Track with \(carrier)"), symbol: "shippingbox", kind: .open(url)))
            return actions
        }

        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .address, .date, .link]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, options: [], range: whole) {
            switch match.resultType {
            case .phoneNumber:
                // Only when the whole text is the number, not a sentence that happens to contain one.
                guard match.range.length >= whole.length - 2, let number = match.phoneNumber else { continue }
                let digits = number.filter { $0.isNumber || $0 == "+" }
                if let call = URL(string: "tel:\(digits)") { actions.append(ClipAction(id: "call", title: String(localized: "Call"), symbol: "phone", kind: .open(call))) }
                if let sms = URL(string: "sms:\(digits)") { actions.append(ClipAction(id: "message", title: String(localized: "Message"), symbol: "message", kind: .open(sms))) }
                if let facetime = URL(string: "facetime:\(digits)") { actions.append(ClipAction(id: "facetime", title: String(localized: "FaceTime"), symbol: "video", kind: .open(facetime))) }
            case .address:
                let query = (text as NSString).substring(with: match.range)
                var components = URLComponents(string: "https://maps.apple.com/")
                components?.queryItems = [URLQueryItem(name: "q", value: query)]
                if let url = components?.url { actions.append(ClipAction(id: "maps", title: String(localized: "Show in Maps"), symbol: "map", kind: .open(url))) }
            case .date:
                // A date is only worth an event when it is ahead of us and the text is mostly the date.
                guard let date = match.date, date > now, match.range.length * 2 >= whole.length else { continue }
                actions.append(ClipAction(id: "calendar", title: String(localized: "Add to Calendar"), symbol: "calendar.badge.plus", kind: .calendar(start: date, title: text)))
            case .link:
                // Plain links already have their own open button on the card.
                continue
            default:
                continue
            }
        }
        var seen = Set<String>()
        return actions.filter { seen.insert($0.id).inserted }
    }

    /// A one-event .ics file Calendar will offer to add.
    static func icsData(start: Date, title: String, duration: TimeInterval = 3600, now: Date = Date()) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n")
        }
        let lines = [
            "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Boring Notch//EN", "BEGIN:VEVENT",
            "UID:\(UUID().uuidString)@boringnotch", "DTSTAMP:\(formatter.string(from: now))",
            "DTSTART:\(formatter.string(from: start))", "DTEND:\(formatter.string(from: start.addingTimeInterval(duration)))",
            "SUMMARY:\(escape(String(title.prefix(80))))", "END:VEVENT", "END:VCALENDAR",
        ]
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    @MainActor
    static func run(_ action: ClipAction) {
        switch action.kind {
        case .open(let url):
            NSWorkspace.shared.open(url)
        case .calendar(let start, let title):
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Boring Notch Event.ics")
            do {
                try icsData(start: start, title: title).write(to: url, options: .atomic)
                NSWorkspace.shared.open(url)
            } catch {
                Log.general.error("Couldn't write the calendar event: \(error.localizedDescription)")
            }
        }
    }
}
