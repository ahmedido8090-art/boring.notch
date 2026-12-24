//
//  PCAudioPlayer.swift
//  boringNotch
//
//  Plays the PC's sound on this Mac while its screen is open. Sound arrives in small bursts, so it goes through a short
//  cushion (about 60 ms) that the audio engine drains at a steady pace: a late burst no longer causes a click. If the
//  cushion grows too long it is trimmed instead of letting the delay build up.
//

import AVFoundation
import Foundation

final class PCAudioPlayer: @unchecked Sendable {
    static let shared = PCAudioPlayer()

    private let lock = NSLock()
    private var left: [Float] = []
    private var right: [Float] = []
    private var primed = false
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var sampleRate = 0.0
    private var open = false

    /// The cushion: playback starts once this much has arrived, and stops (to refill) if it runs dry.
    private let startSeconds = 0.06
    private let maxSeconds = 0.20

    func setOpen(_ on: Bool) {
        lock.lock()
        open = on
        if !on { left = []; right = []; primed = false }
        lock.unlock()
        if !on { stopEngine() }
    }

    func play(_ payload: Data) {
        lock.lock()
        let isOpen = open
        lock.unlock()
        guard isOpen, let chunk = AudioPCM.unpack(payload) else { return }
        if sampleRate != Double(chunk.sampleRate) { startEngine(rate: Double(chunk.sampleRate)) }
        let channels = AudioPCM.floats(fromInt16: chunk.samples, channels: chunk.channels)
        lock.lock()
        left += channels[0]
        right += channels.count > 1 ? channels[1] : channels[0]
        let limit = Int(maxSeconds * sampleRate)
        if left.count > limit {
            // Too far behind: drop the oldest so the sound catches up.
            let extra = left.count - Int(startSeconds * sampleRate)
            left.removeFirst(extra)
            right.removeFirst(extra)
        }
        if !primed, Double(left.count) >= startSeconds * sampleRate { primed = true }
        lock.unlock()
    }

    private func startEngine(rate: Double) {
        stopEngine()
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false) else { return }
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frames, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let self else { return noErr }
            self.lock.lock()
            defer { self.lock.unlock() }
            let available = self.primed ? min(Int(frames), self.left.count) : 0
            for (index, buffer) in buffers.enumerated() {
                let out = buffer.mData!.assumingMemoryBound(to: Float.self)
                let source = index == 0 ? self.left : self.right
                for i in 0..<Int(frames) { out[i] = i < available ? source[i] : 0 }
            }
            if available > 0 {
                self.left.removeFirst(available)
                self.right.removeFirst(available)
            }
            if self.primed, self.left.isEmpty { self.primed = false }  // ran dry: refill the cushion before going on
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            source = node
            sampleRate = rate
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
        sampleRate = 0
    }

    static func install() {
        PCLinkClient.shared.onMessage(.audioFromPC) { payload in shared.play(payload) }
        PCLinkClient.shared.onDisconnect { shared.setOpen(false) }
    }
}
