//
//  PCAudioPlayer.swift
//  boringNotch
//
//  Plays the PC's sound on this Mac while its screen is open. Sound arrives in small bursts, so it goes through a short
//  cushion (about 80 ms) held in a fixed ring that the audio engine drains at a steady pace: a late burst no longer causes
//  a click, and nothing is allocated while the sound is playing. If the cushion grows too long it is trimmed instead of
//  letting the delay build up.
//

import AVFoundation
import Defaults
import Foundation
import os

final class PCAudioPlayer: @unchecked Sendable {
    static let shared = PCAudioPlayer()

    private let lock = OSAllocatedUnfairLock()
    private var left: UnsafeMutablePointer<Float>
    private var right: UnsafeMutablePointer<Float>
    private let capacity = 48_000  // a second at 48 kHz; the cushion itself is far shorter
    private var readIndex = 0
    private var fill = 0
    private var primed = false
    private var open = false
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var sampleRate = 0.0

    /// The cushion, in seconds. Set from the "Sound sync" slider: smaller is closer to the picture but easier to crackle.
    private var startSeconds = 0.04
    private var maxSeconds = 0.14
    private var chunksSinceSettingsRead = 0
    // Measurements, written to a file every few seconds so crackle can be understood instead of guessed at.
    private var lastArrival: Double?
    private var gaps: [Double] = []
    private var underruns = 0
    var underrunCount: Int { lock.withLock { underruns } }
    private var trims = 0
    private var reportedAt = Date()

    init() {
        left = .allocate(capacity: capacity)
        right = .allocate(capacity: capacity)
        left.initialize(repeating: 0, count: capacity)
        right.initialize(repeating: 0, count: capacity)
    }

    func setOpen(_ on: Bool) {
        lock.withLock {
            open = on
            if !on { readIndex = 0; fill = 0; primed = false }
        }
        if !on { stopEngine() }
    }

    func play(_ payload: Data) {
        guard lock.withLock({ open }), let chunk = AudioPCM.unpack(payload) else { return }
        chunksSinceSettingsRead += 1
        if chunksSinceSettingsRead >= 50 || sampleRate == 0 {
            chunksSinceSettingsRead = 0
            let cushion = min(0.15, max(0.015, Defaults[.pcLinkSoundCushionMs] / 1000))
            lock.withLock { startSeconds = cushion; maxSeconds = cushion + 0.1 }
        }
        if sampleRate != Double(chunk.sampleRate) { startEngine(rate: Double(chunk.sampleRate)) }
        let arrival = ProcessInfo.processInfo.systemUptime
        if let last = lastArrival { gaps.append((arrival - last) * 1000) }
        lastArrival = arrival
        if Date().timeIntervalSince(reportedAt) >= 5, !gaps.isEmpty { report() }
        let channels = AudioPCM.floats(fromInt16: chunk.samples, channels: chunk.channels)
        let l = channels[0], r = channels.count > 1 ? channels[1] : channels[0]
        lock.withLock {
            let rate = sampleRate
            // Too far behind: drop the oldest so the sound catches up.
            let limit = Int(maxSeconds * rate)
            if fill + l.count > limit {
                let drop = fill + l.count - Int(startSeconds * rate)
                if drop > 0 { let d = min(drop, fill); readIndex = (readIndex + d) % capacity; fill -= d; trims += 1 }
            }
            var write = (readIndex + fill) % capacity
            for i in 0..<min(l.count, capacity - fill) {
                left[write] = l[i]
                right[write] = r[i]
                write = (write + 1) % capacity
                fill += 1
            }
            if !primed, Double(fill) >= startSeconds * rate { primed = true }
        }
    }

    private func report() {
        let sorted = gaps.sorted()
        let line = String(format: "%@ Mac sound in: %d chunks, gap ms median %.1f p99 %.1f max %.1f | underruns %d trims %d | cushion %.0f ms\n",
                          ISO8601DateFormatter().string(from: Date()), sorted.count, sorted[sorted.count / 2], sorted[max(0, Int(Double(sorted.count) * 0.99) - 1)],
                          sorted.last ?? 0, lock.withLock { underruns }, lock.withLock { trims }, startSeconds * 1000)
        gaps = []
        reportedAt = Date()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pcaudio.log")
        if let data = line.data(using: .utf8) {
            if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(data); try? handle.close() } else { try? data.write(to: url) }
        }
    }

    private func startEngine(rate: Double) {
        stopEngine()
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false) else { return }
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frames, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            self.lock.withLock {
                let wanted = Int(frames)
                let available = self.primed ? min(wanted, self.fill) : 0
                for (index, buffer) in buffers.enumerated() {
                    let out = buffer.mData!.assumingMemoryBound(to: Float.self)
                    let from = index == 0 ? self.left : self.right
                    for i in 0..<wanted { out[i] = i < available ? from[(self.readIndex + i) % self.capacity] : 0 }
                }
                self.readIndex = (self.readIndex + available) % self.capacity
                self.fill -= available
                if self.primed, self.fill == 0 { self.primed = false; self.underruns += 1 }  // ran dry: refill the cushion before going on
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            source = node
            lock.withLock { sampleRate = rate }
        } catch {
            NSLog("PC audio couldn't start: \(error)")
            engine.detach(node)
        }
    }

    private func stopEngine() {
        guard let node = source else { return }
        engine.stop()
        engine.detach(node)
        source = nil
        lock.withLock { sampleRate = 0 }
    }

    static func install() {
        PCLinkClient.shared.onMessage(.audioFromPC) { payload in shared.play(payload) }
        PCLinkClient.shared.onDisconnect { shared.setOpen(false) }
    }
}
