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
import Defaults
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

    private var lastRelease = 0.0
    private var cachedDelay = 0.0
    private var delayReadAt = 0.0

    /// How long to hold each picture back: the sound's cushion less what the sound's own path adds anyway (about 25 ms).
    private func displayDelay() -> Double {
        let now = ProcessInfo.processInfo.systemUptime
        if now - delayReadAt > 0.5 {
            delayReadAt = now
            cachedDelay = Defaults[.pcLinkSound] ? max(0, Defaults[.pcLinkSoundCushionMs] / 1000 - 0.025) : 0
        }
        return cachedDelay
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
        // With sound on, the picture waits as long as the sound's cushion so the two stay together. Releases never go
        // out of order, even while the slider is being moved.
        let now = ProcessInfo.processInfo.systemUptime
        let release = max(now + displayDelay(), lastRelease + 0.0005)
        lastRelease = release
        let wait = release - now
        let show = {
            if self.layer.status == .failed { self.layer.flush() }
            self.layer.enqueue(sample)
        }
        if wait < 0.002 { DispatchQueue.main.async(execute: show) } else { DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: show) }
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
    private var displayOffLabel: NSTextField?

    /// The PC says it has no picture to send (its monitor is off or disconnected): say so over the black window.
    func setDisplayOff(_ off: Bool) {
        displayOffLabel?.isHidden = !off
    }
    @Published private(set) var isOpen = false

    override init() {
        super.init()
        let renderer = self.renderer
        PCLinkClient.shared.onMessage(.videoFromPC) { payload in
            renderer.handle(payload: payload, clockOffset: PCLinkClient.shared.clockOffset)
        }
        PCLinkClient.shared.onDisconnect { renderer.reset() }
    }

    private var qualityWatcher: Task<Void, Never>?

    func open() {
        if !isOpen { PCAutoQualityController.shared.restart() }
        PCLinkClient.shared.watchPC(true)
        if qualityWatcher == nil {
            // Changing the quality while the window is open restarts the picture at the new setting.
            qualityWatcher = Task { @MainActor [weak self] in
                for await _ in Defaults.updates(.pcLinkQuality, initial: false) {
                    if self?.isOpen == true { PCLinkClient.shared.watchPC(true) }
                }
            }
        }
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
        let content = PCInputView(frame: NSRect(origin: .zero, size: size))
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
        let off = NSTextField(labelWithString: String(localized: "The PC's display is off, so there is no picture.\nControl and sound still work. Turn the monitor back on, or use a dummy HDMI plug."))
        off.textColor = .white
        off.alignment = .center
        off.font = .systemFont(ofSize: 14, weight: .medium)
        off.backgroundColor = NSColor.black.withAlphaComponent(0.7)
        off.drawsBackground = true
        off.isHidden = true
        off.sizeToFit()
        off.frame.origin = NSPoint(x: (size.width - off.frame.width) / 2, y: (size.height - off.frame.height) / 2)
        off.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        content.addSubview(off)
        displayOffLabel = off
        renderer.onStats = { [weak self] stats in
            let rtt = PCLinkClient.shared.status.roundTripMs.map { String(format: "ping %.0f ms", $0) } ?? "ping —"
            let transit = stats.transitMs.map { String(format: "transit %.0f ms", $0) } ?? "transit —"
            let text = String(format: "%dx%d  %.0f fps  %.1f Mbit/s  ", stats.width, stats.height, stats.fps, stats.megabitsPerSecond) + rtt + "  " + transit
            DispatchQueue.main.async {
                PCAutoQualityController.shared.feed(stats)
                self?.statsLabel?.stringValue = text
                if stats.width > 0, stats.height > 0 { (self?.window?.contentView as? PCInputView)?.aspect = CGFloat(stats.width) / CGFloat(stats.height) }
            }
        }
        window.contentView = content
        window.makeFirstResponder(content)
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
        displayOffLabel = nil
        isOpen = false
    }
}

/// Collects what you do in the viewer window and sends it to the PC in small batches (a mouse move per frame at most).
final class PCInputSender: @unchecked Sendable {
    static let shared = PCInputSender()
    private let queue = DispatchQueue(label: "boringNotch.pclink.inputsend", qos: .userInteractive)
    private var pending: [PCLink.InputEvent] = []
    private var scheduled = false

    func send(_ event: PCLink.InputEvent) {
        queue.async { [self] in
            // A move replaces the move before it: only where the pointer is now matters.
            if event.action == .move, let last = pending.last, last.action == .move { pending.removeLast() }
            pending.append(event)
            if !scheduled {
                scheduled = true
                queue.asyncAfter(deadline: .now() + .milliseconds(6)) { [self] in
                    scheduled = false
                    let batch = pending
                    pending = []
                    if !batch.isEmpty { PCLinkClient.shared.sendJSON(.input, batch) }
                }
            }
        }
    }
}

/// The view that shows the picture and passes your mouse and keyboard on to the PC.
final class PCInputView: NSView {
    /// The picture's shape, so positions are measured on the picture and not on the black bars around it.
    var aspect: CGFloat = 16.0 / 9.0
    private var lastFlags: NSEvent.ModifierFlags = []
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // Drop files on the picture to send them to the PC.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { Defaults[.pcLinkPaused] ? [] : .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        PCFileTransfer.shared.send(urls: urls)
        return true
    }

    private var allowed: Bool { Defaults[.pcLinkControlPC] && !Defaults[.pcLinkPaused] }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .enabledDuringMouseDrag], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func videoRect() -> CGRect {
        let b = bounds
        guard b.width > 0, b.height > 0 else { return b }
        let width = min(b.width, b.height * aspect)
        let height = width / aspect
        return CGRect(x: (b.width - width) / 2, y: (b.height - height) / 2, width: width, height: height)
    }

    private func position(_ event: NSEvent) -> (Double, Double) {
        let p = convert(event.locationInWindow, from: nil)
        let r = videoRect()
        return (Double(min(1, max(0, (p.x - r.minX) / r.width))), Double(min(1, max(0, 1 - (p.y - r.minY) / r.height))))
    }

    private func mouse(_ event: NSEvent, _ action: PCLink.InputEvent.Action, button: Int = 0) {
        guard allowed else { return }
        let (x, y) = position(event)
        PCInputSender.shared.send(.init(action: action, x: x, y: y, button: button))
    }

    override func mouseMoved(with event: NSEvent) { mouse(event, .move) }
    override func mouseDragged(with event: NSEvent) { mouse(event, .move) }
    override func rightMouseDragged(with event: NSEvent) { mouse(event, .move) }
    override func otherMouseDragged(with event: NSEvent) { mouse(event, .move) }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); mouse(event, .down, button: 0) }
    override func mouseUp(with event: NSEvent) { mouse(event, .up, button: 0) }
    override func rightMouseDown(with event: NSEvent) { mouse(event, .down, button: 1) }
    override func rightMouseUp(with event: NSEvent) { mouse(event, .up, button: 1) }
    override func otherMouseDown(with event: NSEvent) { mouse(event, .down, button: 2) }
    override func otherMouseUp(with event: NSEvent) { mouse(event, .up, button: 2) }

    override func scrollWheel(with event: NSEvent) {
        guard allowed else { return }
        // Trackpads report points, mice report lines; the PC wants lines.
        let scale: Double = event.hasPreciseScrollingDeltas ? 0.1 : 1
        PCInputSender.shared.send(.init(action: .scroll, dx: Double(event.scrollingDeltaX) * scale, dy: Double(event.scrollingDeltaY) * scale))
    }

    private func key(_ event: NSEvent, pressed: Bool) {
        guard allowed, let name = RemoteInput.name(forMacCode: Int(event.keyCode)) else { return }
        PCInputSender.shared.send(.init(action: .key, key: name, pressed: pressed))
    }

    override func keyDown(with event: NSEvent) { key(event, pressed: true) }
    override func keyUp(with event: NSEvent) { key(event, pressed: false) }
    /// Command shortcuts are offered to the menus first: while this window has focus they belong to the PC.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard allowed, window?.firstResponder === self else { return false }
        if event.type == .keyDown { key(event, pressed: true) }
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        guard allowed else { return }
        let now = event.modifierFlags.intersection([.shift, .command, .option, .control, .capsLock])
        let changes: [(NSEvent.ModifierFlags, String)] = [(.shift, "shift"), (.command, "primary"), (.option, "alt"), (.control, "secondary"), (.capsLock, "capslock")]
        for (flag, name) in changes where now.contains(flag) != lastFlags.contains(flag) {
            PCInputSender.shared.send(.init(action: .key, key: name, pressed: now.contains(flag)))
        }
        lastFlags = now
    }

    /// Losing focus must not leave a key or button held down on the PC.
    override func resignFirstResponder() -> Bool {
        lastFlags = []
        PCInputSender.shared.send(.init(action: .release))
        return super.resignFirstResponder()
    }
}
