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

        static let idle = NowPlaying(title: "", artist: "", isPlaying: false, elapsed: 0, duration: 0)
    }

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
        case command(Command)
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
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        if request.method == "GET", path == "/state" { return .state }
        if request.method == "POST", path.hasPrefix("/command/"), let command = Command(rawValue: String(path.dropFirst("/command/".count))) {
            return .command(command)
        }
        return .unknown
    }

    static func response(status: Int, body: Data = Data()) -> Data {
        let reason = [200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 429: "Too Many Requests"][status] ?? "Error"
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
