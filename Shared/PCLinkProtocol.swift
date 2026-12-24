//
//  PCLinkProtocol.swift
//  Shared
//
//  What the Mac and the Windows companion say to each other over one encrypted (TLS) connection:
//  typed, length-prefixed messages. Video, input, clipboard, power and sound all share the connection.
//  The pure parts live here so they can be tested; the companion (companion/windows/bn_link.py)
//  implements the same bytes.
//

import CryptoKit
import Foundation

enum PCLink {
    /// The companion listens here (the Watch link uses 48765).
    static let port: UInt16 = 48800
    /// The most one message may carry; anything bigger is refused and the connection dropped.
    static let maxPayload = 8 * 1024 * 1024
    static let headerSize = 5

    enum Kind: UInt8 {
        case hello = 0x01
        case pairProof = 0x02
        case pairResult = 0x03
        case auth = 0x04
        case authResult = 0x05
        /// H.264 from the PC's screen, with a capture timestamp.
        case videoFromPC = 0x10
        case videoFromMac = 0x11
        case input = 0x20
        case clipboard = 0x30
        /// A copied picture, as PNG bytes.
        case clipboardImage = 0x31
        case power = 0x40
        case audioFromPC = 0x50
        case audioFromMac = 0x51
        case ping = 0x60
        case pong = 0x61
        case pause = 0x70
        case status = 0x71
        /// Files: an offer (JSON id, name, size), numbered chunks, a closing hash, or a cancel.
        case fileOffer = 0x80
        case fileChunk = 0x81
        case fileDone = 0x82
        case fileCancel = 0x83
        /// Updating the companion: the files (Mac to PC) and how it went (PC to Mac).
        case update = 0x90
        case updateStatus = 0x91
    }

    struct Message: Equatable {
        var kind: Kind
        var payload: Data
    }

    /// 1 byte kind, 4 bytes big-endian length, then the payload.
    static func encode(_ message: Message) -> Data {
        var out = Data(capacity: headerSize + message.payload.count)
        out.append(message.kind.rawValue)
        var length = UInt32(message.payload.count).bigEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(message.payload)
        return out
    }

    /// Collects bytes as they arrive and hands back whole messages. After `failed` is set the stream can't be trusted.
    struct Decoder {
        private var buffer = Data()
        private(set) var failed = false

        mutating func feed(_ data: Data) -> [Message] {
            guard !failed else { return [] }
            buffer.append(data)
            var out: [Message] = []
            while buffer.count >= PCLink.headerSize {
                let start = buffer.startIndex
                let rawKind = buffer[start]
                let length = buffer[(start + 1)..<(start + 5)].reduce(0) { ($0 << 8) | Int($1) }
                guard let kind = Kind(rawValue: rawKind), length <= PCLink.maxPayload else {
                    failed = true
                    buffer.removeAll()
                    return out
                }
                guard buffer.count >= PCLink.headerSize + length else { break }
                let payload = buffer[(start + 5)..<(start + 5 + length)]
                out.append(Message(kind: kind, payload: Data(payload)))
                buffer = Data(buffer[(start + 5 + length)...])
            }
            return out
        }
    }

    enum Role: String { case mac, pc }

    /// Proves knowledge of the pairing code and binds it to the certificate the sender saw, so a machine in the
    /// middle presenting its own certificate can't make the two proofs agree. Hex of HMAC-SHA256.
    static func pairingProof(code: String, role: Role, certificateFingerprint: String) -> String {
        let key = SymmetricKey(data: Data(code.utf8))
        let message = Data("\(role.rawValue)|\(certificateFingerprint.lowercased())".utf8)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: key)).map { String(format: "%02x", $0) }.joined()
    }

    /// Constant-time comparison for proofs and tokens.
    static func matches(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// SHA-256 of a certificate's DER bytes, lowercase hex: what the Mac pins.
    static func fingerprint(ofCertificateDER der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// Normalised positions travel as 0...1 of the shared screen, so neither side needs the other's resolution.
    struct InputEvent: Codable, Equatable {
        enum Action: String, Codable { case move, down, up, scroll, key, release }
        var action: Action
        var x: Double?
        var y: Double?
        /// 0 left, 1 right, 2 middle.
        var button: Int?
        var dx: Double?
        var dy: Double?
        /// A platform-neutral key name such as "a", "enter", "left".
        var key: String?
        var pressed: Bool?
        var modifiers: [String]?
    }
}
