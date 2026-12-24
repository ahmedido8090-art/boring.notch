//
//  AudioPCM.swift
//  Shared
//
//  Sound between the two computers is plain 16-bit PCM in small chunks: a 5-byte header (sample rate as a big-endian
//  UInt32, channel count) and then interleaved samples. At 48 kHz stereo that is about 1.5 Mbit/s, nothing on a home network.
//

import Foundation

enum AudioPCM {
    static func pack(sampleRate: Int, channels: Int, samples: Data) -> Data {
        var out = Data()
        var rate = UInt32(sampleRate).bigEndian
        withUnsafeBytes(of: &rate) { out.append(contentsOf: $0) }
        out.append(UInt8(channels))
        out.append(samples)
        return out
    }

    static func unpack(_ payload: Data) -> (sampleRate: Int, channels: Int, samples: Data)? {
        guard payload.count > 5 else { return nil }
        let rate = payload.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        let channels = Int(payload[payload.startIndex + 4])
        guard (8_000...192_000).contains(rate), (1...2).contains(channels) else { return nil }
        let samples = payload.dropFirst(5)
        guard samples.count % (2 * channels) == 0 else { return nil }
        return (rate, channels, Data(samples))
    }

    /// One array of Float per channel (-1...1) to interleaved little-endian Int16.
    static func interleavedInt16(from channels: [[Float]]) -> Data {
        guard let frames = channels.first?.count, channels.allSatisfy({ $0.count == frames }) else { return Data() }
        var out = [Int16](repeating: 0, count: frames * channels.count)
        for f in 0..<frames {
            for (c, channel) in channels.enumerated() {
                out[f * channels.count + c] = Int16((max(-1, min(1, channel[f])) * 32767).rounded())
            }
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Interleaved little-endian Int16 back to one Float array per channel.
    static func floats(fromInt16 data: Data, channels: Int) -> [[Float]] {
        let total = data.count / 2
        let frames = total / max(1, channels)
        var out = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channels)
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for f in 0..<frames { for c in 0..<channels { out[c][f] = Float(Int16(littleEndian: samples[f * channels + c])) / 32768 } }
        }
        return out
    }
}
