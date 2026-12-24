//
//  H264Stream.swift
//  Shared
//
//  Small pure helpers for the video that travels between the PC and the Mac: cutting a byte stream
//  into NAL units, and turning Annex B (start codes) into the length-prefixed form macOS wants.
//

import Foundation

enum H264Stream {
    /// The NAL units in an Annex B buffer (without their start codes).
    static func nalUnits(in data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var starts: [(code: Int, payload: Int)] = []
        var i = 0
        while i + 3 <= bytes.count {
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                starts.append((i, i + 3))
                i += 3
            } else if i + 4 <= bytes.count, bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 0, bytes[i + 3] == 1 {
                starts.append((i, i + 4))
                i += 4
            } else {
                i += 1
            }
        }
        var out: [Data] = []
        for (n, start) in starts.enumerated() {
            let end = n + 1 < starts.count ? starts[n + 1].code : bytes.count
            if end > start.payload { out.append(Data(bytes[start.payload..<end])) }
        }
        return out
    }

    /// 5 = a picture that can be decoded on its own, 1 = a dependent one, 7 = SPS, 8 = PPS, 9 = frame delimiter.
    static func type(of nal: Data) -> Int? { nal.first.map { Int($0 & 0x1F) } }

    /// The pictures' NAL units as 4-byte length + bytes each, leaving out parameter sets and delimiters.
    static func avcc(from nals: [Data]) -> Data {
        var out = Data()
        for nal in nals {
            guard let t = type(of: nal), t == 1 || t == 5 else { continue }
            var length = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
            out.append(nal)
        }
        return out
    }

    static func isKeyFrame(_ nals: [Data]) -> Bool { nals.contains { type(of: $0) == 5 } }
    static func sps(_ nals: [Data]) -> Data? { nals.first { type(of: $0) == 7 } }
    static func pps(_ nals: [Data]) -> Data? { nals.first { type(of: $0) == 8 } }

    /// One video message: 8 bytes capture time (seconds on the sender's clock, a big-endian Double), then the picture's Annex B bytes.
    static func packFrame(captureTime: Double, annexB: Data) -> Data {
        var bits = captureTime.bitPattern.bigEndian
        var out = Data()
        withUnsafeBytes(of: &bits) { out.append(contentsOf: $0) }
        out.append(annexB)
        return out
    }

    static func unpackFrame(_ payload: Data) -> (captureTime: Double, annexB: Data)? {
        guard payload.count > 8 else { return nil }
        let bits = payload.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return (Double(bitPattern: bits), payload.dropFirst(8))
    }

    /// Turns what the Mac's encoder produces (4-byte lengths) into Annex B, putting the parameter sets in front of key frames.
    static func annexB(fromAVCC data: Data, parameterSets: [Data]? = nil) -> Data {
        let start = Data([0, 0, 0, 1])
        var out = Data()
        if let parameterSets { for set in parameterSets { out.append(start); out.append(set) } }
        let bytes = [UInt8](data)
        var i = 0
        while i + 4 <= bytes.count {
            let length = (Int(bytes[i]) << 24) | (Int(bytes[i + 1]) << 16) | (Int(bytes[i + 2]) << 8) | Int(bytes[i + 3])
            i += 4
            guard length > 0, i + length <= bytes.count else { break }
            out.append(start)
            out.append(contentsOf: bytes[i..<(i + length)])
            i += length
        }
        return out
    }
}
