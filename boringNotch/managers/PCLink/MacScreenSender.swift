//
//  MacScreenSender.swift
//  boringNotch
//
//  Sends this Mac's screen to the PC: ScreenCaptureKit grabs it, the Mac's video hardware compresses it
//  to H.264 as fast as it can, and each picture goes over the link. Only runs while the PC is watching.
//

import AppKit
import Defaults
import CoreMedia
import Foundation
import ScreenCaptureKit
import VideoToolbox

final class MacScreenSender: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let shared = MacScreenSender()

    private let queue = DispatchQueue(label: "boringNotch.pclink.capture", qos: .userInteractive)
    private var stream: SCStream?
    private var session: VTCompressionSession?
    private var running = false
    private var needKeyFrame = true
    /// What the PC sees of the screen, for turning its mouse positions back into points.
    private(set) var displayFrame = CGRect.zero

    /// What the PC asked for; it decides the size and bit rate of what is sent.
    private(set) var quality = PCQuality.balanced

    func start(quality: PCQuality = .balanced) {
        queue.async { [self] in
            guard !running else { return }
            self.quality = quality
            running = true
            Task { await self.begin() }
        }
    }

    func stop() {
        queue.async { [self] in
            running = false
            let stream = self.stream
            self.stream = nil
            if let session { VTCompressionSessionInvalidate(session) }
            session = nil
            Task { try? await stream?.stopCapture() }
        }
    }

    var isRunning: Bool { queue.sync { running } }

    func requestKeyFrame() { queue.async { self.needKeyFrame = true } }

    private func begin() async {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            PCLinkClient.shared.sendJSON(.status, ["cmd": PCLinkValue.string("macCapture"), "state": PCLinkValue.string("denied")])
            queue.async { self.running = false }
            return
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return }
            // Up to 1440 tall: the PC's 1080p screen then shrinks it, which keeps small text crisp.
            let scale = min(1, quality.macMaxHeight / Double(display.height))
            let width = Int((Double(display.width) * scale / 2).rounded()) * 2
            let height = Int((Double(display.height) * scale / 2).rounded()) * 2
            displayFrame = display.frame
            let config = SCStreamConfiguration()
            config.width = width
            config.height = height
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(quality.framesPerSecond))
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.showsCursor = true
            // Say which colours these are, so the PC's player doesn't guess (untagged video looks washed out).
            config.colorSpaceName = CGColorSpace.sRGB
            config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
            config.queueDepth = 3
            // The Mac's sound goes along, but never what this app itself plays (the PC's sound), or it would echo.
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try makeEncoder(width: width, height: height)
            PCLinkClient.shared.sendJSON(.status, ["cmd": PCLinkValue.string("macInfo"), "width": PCLinkValue.number(Double(width)), "height": PCLinkValue.number(Double(height))])
            try await stream.startCapture()
            queue.async { self.stream = stream; self.needKeyFrame = true }
        } catch {
            NSLog("Mac screen capture failed: \(error)")
            PCLinkClient.shared.sendJSON(.status, ["cmd": PCLinkValue.string("macCapture"), "state": PCLinkValue.string("failed")])
            queue.async { self.running = false }
        }
    }

    private func makeEncoder(width: Int, height: Int) throws {
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true] as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard status == noErr, let session else { throw NSError(domain: "PCLink", code: Int(status)) }
        func set(_ key: CFString, _ value: CFTypeRef) { VTSessionSetProperty(session, key: key, value: value) }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, quality.framesPerSecond as CFNumber)
        set(kVTCompressionPropertyKey_AverageBitRate, quality.macBitsPerSecond as CFNumber)
        set(kVTCompressionPropertyKey_DataRateLimits, [quality.macBitsPerSecond / 8 * 2, 1] as CFArray)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, 120 as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 2 as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.session = session
    }

    // MARK: SCStreamOutput

    /// Whether the PC asked for the Mac's sound too.
    var sendAudio = false

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            if running, sendAudio, sampleBuffer.isValid { sendSound(sampleBuffer) }
            return
        }
        guard type == .screen, running, let session, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var properties: CFDictionary?
        if needKeyFrame {
            needKeyFrame = false
            properties = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }
        let captured = Date().timeIntervalSince1970
        VTCompressionSessionEncodeFrame(
            session, imageBuffer: pixels, presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            duration: .invalid, frameProperties: properties, infoFlagsOut: nil
        ) { status, _, encoded in
            guard status == noErr, let encoded else { return }
            Self.send(encoded, captured: captured)
        }
    }

    private func sendSound(_ sampleBuffer: CMSampleBuffer) {
        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sampleBuffer, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard needed > 0 else { return }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { memory.deallocate() }
        let list = memory.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: needed, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block) == noErr else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        var channels: [[Float]] = []
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let samples = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count))
            if buffer.mNumberChannels == 2 {
                // Already interleaved.
                channels = [stride(from: 0, to: count - 1, by: 2).map { samples[$0] }, stride(from: 1, to: count, by: 2).map { samples[$0] }]
            } else {
                channels.append(samples)
            }
        }
        if channels.count == 1 { channels.append(channels[0]) }
        guard channels.count >= 2 else { return }
        let pcm = AudioPCM.interleavedInt16(from: Array(channels.prefix(2)))
        if !pcm.isEmpty { PCLinkClient.shared.send(.audioFromMac, AudioPCM.pack(sampleRate: 48_000, channels: 2, samples: pcm)) }
    }

    private static func send(_ encoded: CMSampleBuffer, captured: Double) {
        guard let block = CMSampleBufferGetDataBuffer(encoded) else { return }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr, let pointer else { return }
        let avcc = Data(bytes: pointer, count: length)
        var sets: [Data]?
        let attachments = CMSampleBufferGetSampleAttachmentsArray(encoded, createIfNecessary: false) as? [[CFString: Any]]
        let isKey = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        if isKey, let format = CMSampleBufferGetFormatDescription(encoded) {
            var found: [Data] = []
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
            for i in 0..<count {
                var p: UnsafePointer<UInt8>?
                var size = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p {
                    found.append(Data(bytes: p, count: size))
                }
            }
            sets = found
        }
        let annexB = H264Stream.annexB(fromAVCC: avcc, parameterSets: sets)
        PCLinkClient.shared.send(.videoFromMac, H264Stream.packFrame(captureTime: captured, annexB: annexB))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("Mac screen capture stopped: \(error)")
        queue.async { self.running = false }
    }

    /// Wires the start and stop commands that arrive from the PC.
    static func install() {
        PCLinkClient.shared.onMessage(.status) { payload in
            guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { return }
            if json["cmd"] as? String == "pcDisplay" {
                let off = json["off"] as? Bool == true
                DispatchQueue.main.async { PCScreenViewer.shared.setDisplayOff(off) }
                return
            }
            guard json["cmd"] as? String == "watchMac" else { return }
            DispatchQueue.main.async {
                MacScreenSender.shared.sendAudio = json["audio"] as? Bool == true && Defaults[.pcLinkSound]
                let wanted = PCQuality(wire: json["quality"])
                if json["on"] as? Bool == true, !Defaults[.pcLinkPaused] {
                    if MacScreenSender.shared.isRunning, MacScreenSender.shared.quality != wanted {
                        // A different quality means a fresh encoder: stop, give it a moment, start again.
                        MacScreenSender.shared.stop()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MacScreenSender.shared.start(quality: wanted) }
                    } else {
                        MacScreenSender.shared.start(quality: wanted)
                    }
                } else {
                    MacScreenSender.shared.stop()
                }
            }
        }
        PCLinkClient.shared.onDisconnect { MacScreenSender.shared.stop() }
    }
}
