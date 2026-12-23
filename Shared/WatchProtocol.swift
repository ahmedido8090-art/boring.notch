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
    static let serviceType = "_boringnotch._tcp"
    /// Longest line either side will buffer; anything bigger is a broken or hostile peer.
    static let maxLineBytes = 16 * 1024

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

    enum Message: Codable, Equatable {
        case hello(code: String)
        case accepted
        case rejected(reason: String)
        case state(NowPlaying)
        case command(Command)
    }

    static func encode(_ message: Message) -> Data? {
        guard var data = try? JSONEncoder().encode(message) else { return nil }
        data.append(0x0A)
        return data
    }

    static func decode(_ line: Data) -> Message? {
        try? JSONDecoder().decode(Message.self, from: line)
    }

    /// Cuts a byte stream into lines. Returns nil from `append` when the peer sends too much without a newline.
    struct LineBuffer {
        private var pending = Data()

        mutating func append(_ data: Data) -> [Data]? {
            pending.append(data)
            var lines: [Data] = []
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                if line.count > WatchProtocol.maxLineBytes { return nil }
                if !line.isEmpty { lines.append(Data(line)) }
                pending = Data(pending[pending.index(after: newline)...])
            }
            return pending.count > WatchProtocol.maxLineBytes ? nil : lines
        }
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
