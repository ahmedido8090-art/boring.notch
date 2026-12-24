//
//  PCAudioPlayer.swift
//  boringNotch
//
//  Plays the PC's sound on this Mac while its screen is open. Keeps only a short queue: if sound arrives faster than it
//  can play, the extra is dropped rather than letting the delay grow.
//

import AVFoundation
import Foundation

final class PCAudioPlayer: @unchecked Sendable {
    static let shared = PCAudioPlayer()
    private let queue = DispatchQueue(label: "boringNotch.pclink.audio")
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var queuedSeconds = 0.0
    private var running = false
    private(set) var isOpen = false

    func setOpen(_ open: Bool) {
        queue.async { [self] in
            isOpen = open
            if !open { stopEngine() }
        }
    }

    func play(_ payload: Data) {
        queue.async { [self] in
            guard isOpen, let chunk = AudioPCM.unpack(payload) else { return }
            if format?.sampleRate != Double(chunk.sampleRate) || format?.channelCount != AVAudioChannelCount(chunk.channels) {
                stopEngine()
                format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(chunk.sampleRate), channels: AVAudioChannelCount(chunk.channels), interleaved: false)
            }
            guard let format else { return }
            if !running { startEngine(format) }
            guard running, queuedSeconds < 0.15 else { return }  // too far behind: skip this bit
            let channels = AudioPCM.floats(fromInt16: chunk.samples, channels: chunk.channels)
            let frames = channels[0].count
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            for (c, samples) in channels.enumerated() { samples.withUnsafeBufferPointer { buffer.floatChannelData![c].update(from: $0.baseAddress!, count: frames) } }
            let seconds = Double(frames) / Double(chunk.sampleRate)
            queuedSeconds += seconds
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                self?.queue.async { self?.queuedSeconds = max(0, (self?.queuedSeconds ?? 0) - seconds) }
            }
        }
    }

    private func startEngine(_ format: AVAudioFormat) {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            node.play()
            running = true
        } catch {
            NSLog("PC audio couldn't start: \(error)")
            engine.detach(node)
        }
    }

    private func stopEngine() {
        guard running else { return }
        node.stop()
        engine.stop()
        engine.detach(node)
        running = false
        queuedSeconds = 0
    }

    static func install() {
        PCLinkClient.shared.onMessage(.audioFromPC) { payload in shared.play(payload) }
        PCLinkClient.shared.onDisconnect { shared.setOpen(false) }
    }
}
