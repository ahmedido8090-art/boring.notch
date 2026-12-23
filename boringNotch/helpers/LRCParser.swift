//
//  LRCParser.swift
//  boringNotch
//
//  Parses synced lyrics in LRC form: `[mm:ss.xx] line`, several stamps on one
//  line (`[00:10.00][00:50.00] chorus`) and the "enhanced" per-word stamps
//  (`[00:12.00] <00:12.00>Hel<00:12.30>lo <00:12.60>world`).
//

import Foundation

struct WordTiming: Codable, Equatable {
    /// Seconds after the line starts.
    var offset: Double
    var text: String
}

struct LyricLine: Codable, Equatable {
    var time: Double
    var text: String
    /// Present only when the source carried per-word stamps.
    var words: [WordTiming]?
}

enum LRCParser {
    private static let lineStamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordStamp = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#)

    /// `[offset:+500]` shifts every line: a positive value shows the lyrics that many milliseconds sooner.
    private static let offsetTag = try! NSRegularExpression(pattern: #"^\s*\[offset:\s*([+-]?\d+)\s*\]"#, options: [.anchorsMatchLines, .caseInsensitive])

    static func parse(_ lrc: String) -> [LyricLine] {
        var shift = 0.0
        if let match = offsetTag.firstMatch(in: lrc, range: NSRange(location: 0, length: (lrc as NSString).length)) {
            shift = (Double((lrc as NSString).substring(with: match.range(at: 1))) ?? 0) / 1000
        }
        var result: [LyricLine] = []
        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let full = NSRange(location: 0, length: (line as NSString).length)
            let stamps = lineStamp.matches(in: line, range: full)
            // Stamps must lead the line; a `[ar:Artist]` tag has no digits and never matches.
            var end = 0
            var times: [Double] = []
            for match in stamps {
                guard match.range.location == end else { break }
                times.append(seconds(in: line, match))
                end = match.range.location + match.range.length
            }
            guard !times.isEmpty else { continue }

            let body = (line as NSString).substring(from: end).trimmingCharacters(in: .whitespaces)
            let (text, words) = splitWords(body)
            guard !text.isEmpty else { continue }
            for rawTime in times {
                let time = max(0, rawTime - shift)
                var entry = LyricLine(time: time, text: text, words: nil)
                if let words { entry.words = words.map { WordTiming(offset: max(0, $0.offset - rawTime), text: $0.text) } }
                result.append(entry)
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Plain text plus, when the line has word stamps, each piece with its absolute time.
    private static func splitWords(_ body: String) -> (String, [WordTiming]?) {
        let ns = body as NSString
        let stamps = wordStamp.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !stamps.isEmpty else { return (body, nil) }
        var words: [WordTiming] = []
        for (index, match) in stamps.enumerated() {
            let start = match.range.location + match.range.length
            let end = index + 1 < stamps.count ? stamps[index + 1].range.location : ns.length
            let piece = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
            if !piece.trimmingCharacters(in: .whitespaces).isEmpty {
                words.append(WordTiming(offset: seconds(in: body, match), text: piece))
            }
        }
        let leading = ns.substring(to: stamps[0].range.location).trimmingCharacters(in: .whitespaces)
        let text = (leading.isEmpty ? "" : leading + " ") + words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        return (text, words.isEmpty ? nil : words)
    }

    private static func seconds(in string: String, _ match: NSTextCheckingResult) -> Double {
        let ns = string as NSString
        let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
        let secs = Double(ns.substring(with: match.range(at: 2))) ?? 0
        var fraction = 0.0
        let range = match.range(at: 3)
        if range.location != NSNotFound {
            let digits = ns.substring(with: range)
            fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
        }
        return minutes * 60 + secs + fraction
    }
}
