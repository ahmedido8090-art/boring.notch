//
//  WatchProtocol.swift
//  Shared by the Mac app and the Watch app
//
//  What the Mac and the Watch say to each other over the local network: one JSON
//  message per line. The Watch must send the pairing code (shown in the Mac's Settings)
//  before the Mac accepts a command or shares what is playing.
//

import Foundation

enum WatchProtocol {
    /// The Mac listens here. Plain HTTP on the local network: a watch can't rely on Bonjour or raw sockets,
    /// but URLSession works, so the Watch app asks for the Mac's address once.
    static let port: UInt16 = 48765
    static let codeHeader = "X-Pairing-Code"
    /// Most a request may be before it is refused.
    static let maxRequestBytes = 8 * 1024

    struct NowPlaying: Codable, Equatable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var elapsed: Double
        var duration: Double
        /// The lyric line being sung right now, when synced lyrics are available.
        var lyric: String? = nil
        /// The cover's main colour as red, green, blue (0...1), so the watch can match it.
        var color: [Double]? = nil

        static let idle = NowPlaying(title: "", artist: "", isPlaying: false, elapsed: 0, duration: 0)
    }

    /// One recent clipboard text.
    struct WatchClip: Codable, Equatable, Identifiable {
        var id: String
        var text: String
    }

    /// How many clipboard items the watch gets, and how much of each.
    static let maxClips = 5
    static let maxClipLength = 300

    /// One of today's tasks in the notch.
    struct WatchTask: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var done: Bool
    }

    /// What the Mac is doing, for the Mac page on the watch.
    struct MacStatus: Codable, Equatable {
        var batteryPercent: Int?
        var isCharging: Bool
        var volume: Double?
        var tasksOpen: Int

        static let unknown = MacStatus(batteryPercent: nil, isCharging: false, volume: nil, tasksOpen: 0)
    }

    /// Longest text the watch may send in one go.
    static let maxTextLength = 500

    enum Command: String, Codable, CaseIterable {
        case togglePlay, next, previous
    }

    struct Request: Equatable {
        var method: String
        var path: String
        var code: String?
    }

    enum ParseResult: Equatable {
        case incomplete
        case invalid
        case request(Request)
    }

    enum Route: Equatable {
        case state
        case status
        case tasks
        case clips
        case slide(next: Bool)
        case screen(lock: Bool)
        case command(Command)
        case toggleTask(id: String)
        case addTask(title: String)
        case copyText(String)
        case showMessage(String)
        case setVolume(Double)
        case unknown
    }

    /// Reads the head of an HTTP request. Bodies are never read: every route is a GET, or a POST with nothing in it.
    static func parse(_ data: Data) -> ParseResult {
        let terminator = Data("\r\n\r\n".utf8)
        guard let end = data.range(of: terminator) else {
            return data.count > maxRequestBytes ? .invalid : .incomplete
        }
        guard end.lowerBound <= maxRequestBytes, let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/") else { return .invalid }
        var code: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].lowercased() == codeHeader.lowercased() {
                code = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return .request(Request(method: String(parts[0]), path: String(parts[1]), code: code))
    }

    static func route(_ request: Request) -> Route {
        let parts = URLComponents(string: "http://x" + request.path)
        let path = parts?.path ?? request.path
        func value(_ name: String) -> String? { parts?.queryItems?.first { $0.name == name }?.value }
        /// Text arrives in the query string; empty or oversized text is refused rather than cut.
        func text(_ name: String) -> String? {
            guard let raw = value(name) else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.count > maxTextLength ? nil : trimmed
        }
        if request.method == "GET" {
            switch path {
            case "/state": return .state
            case "/status": return .status
            case "/tasks": return .tasks
            case "/clipboard": return .clips
            default: return .unknown
            }
        }
        guard request.method == "POST" else { return .unknown }
        if path.hasPrefix("/command/"), let command = Command(rawValue: String(path.dropFirst("/command/".count))) {
            return .command(command)
        }
        switch path {
        case "/clicker/next": return .slide(next: true)
        case "/clicker/previous": return .slide(next: false)
        case "/screen/lock": return .screen(lock: true)
        case "/screen/sleep": return .screen(lock: false)
        case "/tasks/toggle": if let id = value("id"), !id.isEmpty, id.count <= 64 { return .toggleTask(id: id) }
        case "/tasks/add": if let title = text("title") { return .addTask(title: title) }
        case "/clipboard": if let t = text("text") { return .copyText(t) }
        case "/message": if let t = text("text") { return .showMessage(t) }
        case "/volume": if let level = value("level").flatMap(Double.init), level.isFinite { return .setVolume(min(1, max(0, level))) }
        default: break
        }
        return .unknown
    }

    static func response(status: Int, body: Data = Data()) -> Data {
        let reason = [200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 429: "Too Many Requests", 500: "Server Error", 503: "Service Unavailable"][status] ?? "Error"
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        if !body.isEmpty { head += "Content-Type: application/json\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }
}

/// Checks pairing codes and locks out guessing: a 6-digit code is only safe if tries are limited.
struct PairingGate {
    enum Verdict: Equatable { case accepted, wrong, lockedOut(until: Date) }

    let code: String
    var maxFailures = 5
    var lockout: TimeInterval = 300
    private(set) var failures = 0
    private(set) var lockedUntil: Date?

    init(code: String, maxFailures: Int = 5, lockout: TimeInterval = 300) {
        self.code = code
        self.maxFailures = maxFailures
        self.lockout = lockout
    }

    mutating func check(_ attempt: String, now: Date = Date()) -> Verdict {
        if let until = lockedUntil {
            if now < until { return .lockedOut(until: until) }
            lockedUntil = nil
            failures = 0
        }
        if Self.sameText(attempt, code) {
            failures = 0
            return .accepted
        }
        failures += 1
        if failures >= maxFailures {
            let until = now.addingTimeInterval(lockout)
            lockedUntil = until
            return .lockedOut(until: until)
        }
        return .wrong
    }

    /// Compares without stopping at the first difference.
    static func sameText(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = x.count ^ y.count
        for i in 0..<min(x.count, y.count) { diff |= Int(x[i] ^ y[i]) }
        return diff == 0
    }

    static func makeCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }
}
