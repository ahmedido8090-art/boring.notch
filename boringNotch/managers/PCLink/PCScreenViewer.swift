//
//  PCScreenViewer.swift
//  boringNotch
//
//  A window that shows the PC's screen. The PC sends H.264; this decodes it with the Mac's video hardware
//  and puts each picture on screen as soon as it arrives.
//

import AppKit
import AVFoundation
import CoreMedia
import Foundation

/// Turns the PC's frames into pictures on a display layer, and keeps the numbers that describe the delay.
final class PCVideoRenderer: @unchecked Sendable {
    let layer = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?
    private var spsPPS: (Data, Data)?
    private var waitingForKeyFrame = true
    private(set) var stats = Stats()
    var onStats: ((Stats) -> Void)?

    struct Stats: Equatable {
        var fps = 0.0
        var megabitsPerSecond = 0.0
        /// From the PC having the picture to this Mac having received it (needs the clock offset).
        var transitMs: Double?
        var width = 0
        var height = 0
    }

    private var windowStart = Date()
    private var frames = 0
    private var bytes = 0
    private var transit: [Double] = []

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
    }

    func reset() {
        format = nil
        spsPPS = nil
        waitingForKeyFrame = true
        DispatchQueue.main.async { self.layer.flushAndRemoveImage() }
    }

    /// `clockOffset` is the PC's clock minus this Mac's, in seconds, when known.
    func handle(payload: Data, clockOffset: Double?) {
        guard let frame = H264Stream.unpackFrame(payload) else { return }
        let nals = H264Stream.nalUnits(in: frame.annexB)
        if let sps = H264Stream.sps(nals), let pps = H264Stream.pps(nals), (sps, pps) != spsPPS ?? (Data(), Data()) {
            spsPPS = (sps, pps)
            format = Self.makeFormat(sps: sps, pps: pps)
            if let format {
                let size = CMVideoFormatDescriptionGetDimensions(format)
                stats.width = Int(size.width)
                stats.height = Int(size.height)
            }
        }
        if H264Stream.isKeyFrame(nals) { waitingForKeyFrame = false }
        guard !waitingForKeyFrame, let format else { return }
        let avcc = H264Stream.avcc(from: nals)
        guard !avcc.isEmpty, let sample = Self.makeSample(avcc: avcc, format: format) else { return }
        DispatchQueue.main.async {
            if self.layer.status == .failed { self.layer.flush() }
            self.layer.enqueue(sample)
        }
        frames += 1
        bytes += payload.count
        if let clockOffset { transit.append((Date().timeIntervalSince1970 - (frame.captureTime - clockOffset)) * 1000) }
        let elapsed = Date().timeIntervalSince(windowStart)
        if elapsed >= 1 {
            stats.fps = Double(frames) / elapsed
            stats.megabitsPerSecond = Double(bytes) * 8 / elapsed / 1e6
            stats.transitMs = transit.isEmpty ? nil : transit.reduce(0, +) / Double(transit.count)
            frames = 0
            bytes = 0
            transit = []
            windowStart = Date()
            onStats?(stats)
        }
    }

    private static func makeFormat(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        var out: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { spsBuffer in
            pps.withUnsafeBytes { ppsBuffer in
                let pointers = [spsBuffer.bindMemory(to: UInt8.self).baseAddress!, ppsBuffer.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &out)
            }
        }
        return status == noErr ? out : nil
    }

    private static func makeSample(avcc: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let copy = avcc
        let status = copy.withUnsafeBytes { raw -> OSStatus in
            var created: CMBlockBuffer?
            let result = CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: copy.count, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: copy.count, flags: 0, blockBufferOut: &created)
            guard result == noErr, let created else { return result }
            block = created
            return CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: created, offsetIntoDestination: 0, dataLength: copy.count)
        }
        guard status == noErr, let block else { return nil }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var size = copy.count
        guard CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
            let sample else { return nil }
        // Show it the moment it is decoded rather than at its timestamp: this is live.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return sample
    }
}

/// The window itself.
@MainActor
final class PCScreenViewer: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = PCScreenViewer()
    let renderer = PCVideoRenderer()
    private var window: NSWindow?
    private var statsLabel: NSTextField?
    @Published private(set) var isOpen = false

    override init() {
        super.init()
        let renderer = self.renderer
        PCLinkClient.shared.onMessage(.videoFromPC) { payload in
            renderer.handle(payload: payload, clockOffset: PCLinkClient.shared.clockOffset)
        }
        PCLinkClient.shared.onDisconnect { renderer.reset() }
    }

    func open() {
        PCLinkClient.shared.watchPC(true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let size = NSSize(width: 1280, height: 720)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = String(localized: "My PC")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = .black
        window.contentAspectRatio = NSSize(width: 16, height: 9)
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        renderer.layer.frame = content.bounds
        renderer.layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        content.layer?.addSublayer(renderer.layer)
        let label = NSTextField(labelWithString: "")
        label.textColor = .white
        label.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        label.drawsBackground = true
        label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        label.frame = NSRect(x: 8, y: 8, width: 360, height: 18)
        label.autoresizingMask = [.maxXMargin, .maxYMargin]
        content.addSubview(label)
        statsLabel = label
        renderer.onStats = { [weak self] stats in
            let rtt = PCLinkClient.shared.status.roundTripMs.map { String(format: "ping %.0f ms", $0) } ?? "ping —"
            let transit = stats.transitMs.map { String(format: "transit %.0f ms", $0) } ?? "transit —"
            let text = String(format: "%dx%d  %.0f fps  %.1f Mbit/s  ", stats.width, stats.height, stats.fps, stats.megabitsPerSecond) + rtt + "  " + transit
            DispatchQueue.main.async { self?.statsLabel?.stringValue = text }
        }
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
        isOpen = true
    }

    func windowWillClose(_ notification: Notification) {
        PCLinkClient.shared.watchPC(false)
        renderer.reset()
        window = nil
        isOpen = false
    }
}
