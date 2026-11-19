//
//  AudioTapManager.swift
//  boringNotch
//
//  Lightweight system-audio spectrum source for the notch visualizer.
//  Taps the global output mix (Core Audio process tap, macOS 14.2+), runs a small FFT
//  and exposes a handful of smoothed band levels. The tap only exists between
//  start() and stop(), so nothing runs while the visualizer is hidden.
//

import Accelerate
import AudioToolbox
import CoreAudio
import Foundation
import os

@available(macOS 14.2, *)
final class AudioTapManager: @unchecked Sendable {
    static let shared = AudioTapManager()
    static let barCount = 32

    private static let fftSize = 1024
    private static let log2n = vDSP_Length(10)

    private let queue = DispatchQueue(label: "boringNotch.audioTap", qos: .utility)
    private let levelStore = OSAllocatedUnfairLock(initialState: [Float](repeating: 0, count: barCount))

    // Accessed on `queue` only.
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var wanted = false

    private var fftSetup: FFTSetup?
    private var window = [Float](repeating: 0, count: fftSize)
    private var ring = [Float](repeating: 0, count: fftSize)
    private var ringFill = 0
    private var real = [Float](repeating: 0, count: fftSize / 2)
    private var imag = [Float](repeating: 0, count: fftSize / 2)
    private var power = [Float](repeating: 0, count: fftSize / 2)
    private var smoothed = [Float](repeating: 0, count: barCount)
    private var bandEdges = [Int](repeating: 1, count: barCount + 1)

    private init() {
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
        fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))
    }

    /// Latest band levels in 0...1, low to high frequency.
    func levels() -> [Float] {
        levelStore.withLock { $0 }
    }

    func start() {
        queue.async { [self] in
            wanted = true
            guard tapID == kAudioObjectUnknown else { return }
            setUp()
        }
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            tearDown()
            smoothed = [Float](repeating: 0, count: Self.barCount)
            levelStore.withLock { $0 = smoothed }
        }
    }

    // MARK: - Tap lifecycle

    private func setUp() {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true

        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
            NSLog("AudioTapManager: could not create process tap (permission denied?)")
            return
        }
        tapID = tap

        guard let outputUID = Self.defaultOutputDeviceUID() else {
            tearDown()
            return
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "BoringNotchVisualizerTap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]

        var aggregateDevice = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateDevice) == noErr else {
            NSLog("AudioTapManager: could not create aggregate device")
            tearDown()
            return
        }
        aggregateID = aggregateDevice

        configureBands(sampleRate: Self.tapSampleRate(tap) ?? 48_000)

        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateDevice, queue) {
            [weak self] _, inInputData, _, _, _ in
            self?.process(inInputData)
        }
        guard status == noErr, let procID else {
            NSLog("AudioTapManager: could not create IO proc")
            tearDown()
            return
        }
        ioProcID = procID

        guard AudioDeviceStart(aggregateDevice, procID) == noErr else {
            NSLog("AudioTapManager: could not start audio device")
            tearDown()
            return
        }
    }

    private func tearDown() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        ringFill = 0
    }

    // MARK: - Analysis

    private func configureBands(sampleRate: Double) {
        // Log-spaced bands from ~60 Hz to ~12 kHz, at least one FFT bin wide.
        let binWidth = sampleRate / Double(Self.fftSize)
        let lowBin = max(1.0, 60 / binWidth)
        let highBin = min(Double(Self.fftSize / 2 - 1), 12_000 / binWidth)
        var previous = Int(lowBin.rounded())
        bandEdges[0] = previous
        for i in 1...Self.barCount {
            let edge = Int((lowBin * pow(highBin / lowBin, Double(i) / Double(Self.barCount))).rounded())
            previous = max(previous + 1, edge)
            bandEdges[i] = previous
        }
    }

    private func process(_ inputData: UnsafePointer<AudioBufferList>) {
        guard wanted else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard let buffer = buffers.first, let data = buffer.mData else { return }
        let channels = max(1, Int(buffer.mNumberChannels))
        let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        let samples = data.assumingMemoryBound(to: Float.self)

        for frame in 0..<frames {
            ring[ringFill] = samples[frame * channels]
            ringFill += 1
            if ringFill == Self.fftSize {
                analyzeRing()
                ringFill = 0
            }
        }
    }

    private func analyzeRing() {
        guard let fftSetup else { return }
        let half = Self.fftSize / 2

        vDSP.multiply(ring, window, result: &ring)

        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                ring.withUnsafeBufferPointer { ringPtr in
                    ringPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }

        let norm = 1 / Float(Self.fftSize * Self.fftSize)
        for band in 0..<Self.barCount {
            let lo = bandEdges[band]
            let hi = min(bandEdges[band + 1], half)
            guard lo < hi else { continue }
            var mean: Float = 0
            power.withUnsafeBufferPointer { vDSP_meanv($0.baseAddress! + lo, 1, &mean, vDSP_Length(hi - lo)) }
            // Roughly dBFS, with a gentle tilt so highs aren't permanently flat.
            let db = 10 * log10(mean * norm + 1e-12) + Float(band) * 0.9
            let target = min(1, max(0, (db + 62) / 44))
            let coefficient: Float = target > smoothed[band] ? 0.5 : 0.12
            smoothed[band] += (target - smoothed[band]) * coefficient
        }
        levelStore.withLock { $0 = smoothed }
    }

    // MARK: - Core Audio helpers

    private static func defaultOutputDeviceUID() -> String? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
            deviceID != kAudioObjectUnknown
        else { return nil }

        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    private static func tapSampleRate(_ tap: AudioObjectID) -> Double? {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr else { return nil }
        return format.mSampleRate > 0 ? format.mSampleRate : nil
    }
}
