//
//  ProximityGuard.swift
//  boringNotch
//
//  Walk-away dimming. When you haven't touched the Mac for a little while, the built-in camera
//  (at about two pictures a second, never stored) checks whether you are there and how far:
//  a smaller face dims the screen more, no face at all dims it fully after a delay, and as you come
//  back closer it brightens again. Touching the keyboard or mouse restores everything at once and
//  turns the camera off.
//
//  It never changes the display's brightness setting. The dimming is a black layer over the
//  screen, so the Mac's own automatic brightness keeps working untouched, and if the app quits
//  the layer simply disappears.
//

import AppKit
import AVFoundation
import Combine
import CoreMedia
import Defaults
import Foundation
import Vision

/// Turns what the camera saw into how bright the screen should be. Pure.
enum PresenceDimming {
    /// Smooths the face size so one noisy picture can't flicker the screen.
    static func smooth(previous: Double?, reading: Double?) -> Double? {
        guard let reading else { return previous }
        guard let previous else { return reading }
        return previous + (reading - previous) * 0.35
    }

    /// 1 = full brightness, `floor` = as dim as it gets.
    /// - `faceWidth`: the face's width as a fraction of the picture, nil when no face is seen.
    /// - `near`: the face width when sitting at the Mac. At 75% of that or more the screen is full; at 35% or less it is `floor`.
    /// - With no face the previous level is held for `awayAfter` seconds (looking down or turning to talk
    ///   doesn't dim), then it goes to `floor`.
    static func factor(faceWidth: Double?, noFaceFor: TimeInterval, near: Double, awayAfter: TimeInterval, floor: Double, previous: Double) -> Double {
        let floor = min(0.9, max(0.05, floor))
        guard let faceWidth, near > 0 else { return noFaceFor >= awayAfter ? floor : previous }
        let ratio = faceWidth / near
        let t = min(1, max(0, (ratio - 0.35) / (0.75 - 0.35)))
        return floor + (1 - floor) * t
    }

    /// How opaque the black layer is for a brightness factor.
    static func overlayAlpha(for factor: Double) -> Double { min(0.95, max(0, 1 - factor)) }
}

/// What one camera picture showed: the widest face (as a fraction of the picture), and whether a person's upper body was seen when no face was.
struct Sighting: Equatable, Sendable {
    var face: Double?
    var body: Bool
    static let nothing = Sighting(face: nil, body: false)
}

/// Remembers the last few pictures so one missed picture can't mean "gone". A face or a body counts as someone being there;
/// only a few seconds of nothing starts the away timer. Pure.
struct PresenceTracker {
    /// How long nothing may be seen before it counts as nobody being there.
    static let grace: TimeInterval = 3.5
    private(set) var smoothedWidth: Double?
    private(set) var lastSeen: TimeInterval
    private(set) var absentSince: TimeInterval?
    /// DIAGNOSTIC (G): the last 20 pictures' outcomes, for the line in Settings. Remove together with `summary` when the tuning is done.
    private(set) var recent: [Sighting] = []

    init(startedAt: TimeInterval) { lastSeen = startedAt }

    mutating func record(_ sighting: Sighting, at now: TimeInterval) {
        recent.append(sighting)
        if recent.count > 20 { recent.removeFirst() }
        if let face = sighting.face {
            lastSeen = now
            absentSince = nil
            smoothedWidth = PresenceDimming.smooth(previous: smoothedWidth, reading: face)
        } else if sighting.body {
            // Looking down, turned away, glasses glare: someone is there, but the distance isn't known, so the last one holds.
            lastSeen = now
            absentSince = nil
        } else if now - lastSeen >= Self.grace {
            if absentSince == nil { absentSince = now }
            smoothedWidth = nil
        }
    }

    /// Used the keyboard or mouse: you are here.
    mutating func youAreHere(at now: TimeInterval) {
        lastSeen = now
        absentSince = nil
    }

    func noFaceFor(at now: TimeInterval) -> TimeInterval { absentSince.map { now - $0 } ?? 0 }

    /// DIAGNOSTIC (G): how many of the last 20 pictures showed a face, only a body, or nothing.
    var summary: (face: Int, body: Int, nothing: Int) {
        (recent.filter { $0.face != nil }.count, recent.filter { $0.face == nil && $0.body }.count, recent.filter { $0.face == nil && !$0.body }.count)
    }
}

/// Looks at the camera about twice a second and reports what it saw. Runs off the main thread.
private final class FaceSampler: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let onResult: @Sendable (Sighting) -> Void
    private var lastSample = -Double.infinity
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let bodyRequest: VNDetectHumanRectanglesRequest = {
        let request = VNDetectHumanRectanglesRequest()
        request.upperBodyOnly = true
        return request
    }()

    init(onResult: @escaping @Sendable (Sighting) -> Void) { self.onResult = onResult }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard now - lastSample >= 0.5 else { return }
        lastSample = now
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up, options: [:])
        guard (try? handler.perform([faceRequest])) != nil else { return }
        let widest = (faceRequest.results ?? []).map { $0.boundingBox.width }.max()
        // The body is only looked for when no face was found: it costs more, and the face is the better signal.
        var body = false
        if widest == nil, (try? handler.perform([bodyRequest])) != nil { body = !(bodyRequest.results ?? []).isEmpty }
        onResult(Sighting(face: widest.map(Double.init), body: body))
    }
}

@MainActor
final class PresenceDimmer: ObservableObject {
    static let shared = PresenceDimmer()

    /// How bright the screen should be as a fraction of normal (1 = no dimming).
    @Published private(set) var dimFactor: Double = 1
    @Published private(set) var lastFaceWidth: Double?
    @Published private(set) var cameraRunning = false
    @Published private(set) var cameraAuthorized = false
    @Published private(set) var calibrating = false
    @Published private(set) var calibrationFailed = false
    /// DIAGNOSTIC (G): "face 17 · body 2 · nothing 1" over the last 20 pictures, shown in Settings. Remove with `PresenceTracker.summary`.
    @Published private(set) var diagnostic: String?
    private var calibrationEnds: Date?
    private var calibrationSamples: [Double] = []

    /// Input idle time before the camera starts watching.
    static let idleBeforeWatching: TimeInterval = 15
    /// After you start using the Mac again the camera stays on this long before resting, so a short pause doesn't switch it off and on.
    static let cameraLinger: TimeInterval = 8
    /// The first pictures after the camera starts are dark while it sets its exposure.
    static let warmUp: TimeInterval = 1.5

    private var timer: Timer?
    /// Non-nil while the camera is running.
    private var session: AVCaptureSession?
    /// Kept after the camera rests, so starting again reuses it instead of building it anew.
    private var cachedSession: AVCaptureSession?
    private var cachedSampler: FaceSampler?
    private let queue = DispatchQueue(label: "presence.camera")
    private var tracker: PresenceTracker?
    private var warmUpUntil: TimeInterval = 0
    private var activeSince: TimeInterval?
    private var asleep = false
    private var overlays: [ObjectIdentifier: NSWindow] = [:]
    private var observers: [NSObjectProtocol] = []

    var isEnabled: Bool { FeatureFlag.proximity.isEnabled }

    /// Starts or stops to match the settings; cheap to call whenever settings change.
    func refresh() {
        cameraAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if isEnabled {
            if timer == nil { start() }
        } else if timer != nil {
            stop()
        }
    }

    /// Asks macOS for camera access (only ever from the settings button).
    func requestCameraAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Watches for a few seconds and takes your face as "sitting at the Mac".
    func calibrateNear() {
        guard cameraAuthorized, !calibrating else { return }
        calibrationSamples = []
        calibrationEnds = Date().addingTimeInterval(4)
        calibrating = true
        calibrationFailed = false
    }

    private func finishCalibration() {
        calibrating = false
        calibrationEnds = nil
        if calibrationSamples.count >= 2 {
            Defaults[.proximityNearFaceWidth] = calibrationSamples.reduce(0, +) / Double(calibrationSamples.count)
        } else {
            calibrationFailed = true
        }
        calibrationSamples = []
        reset()
    }

    private func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.asleep = true; self?.reset() }
            })
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.asleep = false }
            })
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        reset()
    }

    /// Back to full brightness with the camera off.
    private func reset() {
        stopCamera()
        tracker = nil
        activeSince = nil
        lastFaceWidth = nil
        diagnostic = nil
        if dimFactor != 1 { dimFactor = 1 }
        applyOverlay(instant: true)
    }

    private func tick() {
        guard isEnabled else { return }
        if let ends = calibrationEnds {
            if session == nil { startCamera() }
            if Date() >= ends { finishCalibration() }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // Any input at all brings the screen back at once; only deliberate input (keys, clicks, scrolling) counts as using the Mac.
        let anyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let usingIdle = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? anyIdle
        guard !asleep, cameraAuthorized else {
            if dimFactor != 1 || cameraRunning { reset() }
            return
        }
        // Another app (a video call, say) is using the camera: don't compete with it, and never dim during a call.
        if let device = Self.cameraDevice(), device.isInUseByAnotherApplication {
            if dimFactor != 1 || cameraRunning { reset() }
            return
        }
        if anyIdle < 1.5, dimFactor != 1 {
            dimFactor = 1
            applyOverlay(instant: true)
            tracker?.youAreHere(at: now)   // a fresh start: it must not dim again at the next tick
        }
        if usingIdle < Self.idleBeforeWatching {
            // Using the Mac: no dimming. If the camera is on it stays a little longer in case you stop again, then rests.
            tracker?.youAreHere(at: now)
            guard cameraRunning else { return }
            let since = activeSince ?? now
            activeSince = since
            if now - since >= Self.cameraLinger { reset() }
            return
        }
        activeSince = nil
        if session == nil { startCamera() }
        let near = Defaults[.proximityNearFaceWidth]
        let target = PresenceDimming.factor(
            faceWidth: tracker?.smoothedWidth, noFaceFor: tracker?.noFaceFor(at: now) ?? 0, near: near > 0 ? near : 0.25,
            awayAfter: Defaults[.proximityAwaySeconds], floor: Defaults[.proximityDimLevel], previous: dimFactor)
        if abs(target - dimFactor) > 0.005 {
            dimFactor = target
            applyOverlay(instant: false)
        }
    }

    // MARK: Camera

    private static func cameraDevice() -> AVCaptureDevice? {
        // The Mac's own camera: not an iPhone used as a webcam, which would wake the phone.
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first
    }

    private func startCamera() {
        if cachedSession == nil {
            guard let device = Self.cameraDevice(), let input = try? AVCaptureDeviceInput(device: device) else { return }
            let session = AVCaptureSession()
            // A face is only a few dozen pixels wide in the smallest preset, which is too little to find reliably.
            // 720p gives a face from further back (or turned) enough pixels; at two pictures a second the cost is small.
            session.sessionPreset = [AVCaptureSession.Preset.hd1280x720, .vga640x480, .medium].first { session.canSetSessionPreset($0) } ?? .medium
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            let sampler = FaceSampler { [weak self] sighting in
                Task { @MainActor in self?.received(sighting) }
            }
            output.setSampleBufferDelegate(sampler, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { return }
            session.addInput(input)
            session.addOutput(output)
            cachedSession = session
            cachedSampler = sampler
        }
        guard let session = cachedSession else { return }
        self.session = session
        let now = ProcessInfo.processInfo.systemUptime
        tracker = PresenceTracker(startedAt: now)
        warmUpUntil = now + Self.warmUp
        cameraRunning = true
        queue.async { session.startRunning() }
    }

    private func stopCamera() {
        guard let session else { return }
        self.session = nil
        cameraRunning = false
        queue.async { session.stopRunning() }
    }

    private func received(_ sighting: Sighting) {
        guard session != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= warmUpUntil else { return }
        if calibrating {
            if let width = sighting.face { calibrationSamples.append(width) }
            return
        }
        tracker?.record(sighting, at: now)
        lastFaceWidth = sighting.face
        // DIAGNOSTIC (G)
        if let summary = tracker?.summary {
            diagnostic = "Last \(summary.face + summary.body + summary.nothing) checks: face \(summary.face) · body \(summary.body) · nothing \(summary.nothing)"
        }
    }

    // MARK: Overlay

    /// A black, click-through layer over each screen. It is left out of screenshots and recordings.
    private func applyOverlay(instant: Bool) {
        let alpha = PresenceDimming.overlayAlpha(for: dimFactor)
        if alpha <= 0.005 {
            for window in overlays.values {
                if instant { window.alphaValue = 0; window.orderOut(nil) } else {
                    NSAnimationContext.runAnimationGroup({ $0.duration = 0.8; window.animator().alphaValue = 0 }, completionHandler: {
                        Task { @MainActor in if PresenceDimming.overlayAlpha(for: self.dimFactor) <= 0.005 { window.orderOut(nil) } }
                    })
                }
            }
            return
        }
        // Drop windows for screens that went away, and make one for each new screen.
        let screens = NSScreen.screens
        let live = Set(screens.map { ObjectIdentifier($0) })
        for key in overlays.keys where !live.contains(key) { overlays[key]?.orderOut(nil); overlays[key] = nil }
        for screen in screens {
            let key = ObjectIdentifier(screen)
            let window: NSWindow
            if let existing = overlays[key] {
                window = existing
            } else {
                window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.backgroundColor = .black
                window.isOpaque = false
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.level = .screenSaver
                window.sharingType = .none
                window.isReleasedWhenClosed = false
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                window.alphaValue = 0
                overlays[key] = window
            }
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            if instant {
                window.alphaValue = alpha
            } else {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.8; window.animator().alphaValue = alpha }
            }
        }
    }

    /// An older version dimmed the real brightness and wrote the old value down. If it was left dimmed, put it back once.
    static func restoreLegacyBrightness() {
        let saved = Defaults[.proximityDimBaseline]
        guard saved >= 0 else { return }
        Defaults[.proximityDimBaseline] = -1
        Task { _ = await XPCHelperClient.shared.setScreenBrightness(Float(saved)) }
    }
}

extension Defaults.Keys {
    /// How long, with no face in view, before the screen dims fully.
    static let proximityAwaySeconds = Key<Double>("proximityAwaySeconds", default: 20)
    /// The dimmest the screen gets, as a fraction of its normal brightness.
    static let proximityDimLevel = Key<Double>("proximityDimLevel", default: 0.25)
    /// Face width (fraction of the picture) when sitting at the Mac; 0 until calibrated.
    static let proximityNearFaceWidth = Key<Double>("proximityNearFaceWidth", default: 0)
    /// Only read by the one-time clean-up of the older version that changed the real brightness.
    static let proximityDimBaseline = Key<Double>("proximityDimBaseline", default: -1)
}
