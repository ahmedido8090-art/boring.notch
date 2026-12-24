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

/// Looks at the camera about twice a second and reports the largest face's width, or nil. Runs off the main thread.
private final class FaceSampler: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let onResult: @Sendable (Double?) -> Void
    private var lastSample = -Double.infinity
    private let request = VNDetectFaceRectanglesRequest()

    init(onResult: @escaping @Sendable (Double?) -> Void) { self.onResult = onResult }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard now - lastSample >= 0.5 else { return }
        lastSample = now
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil else { return }
        let widest = (request.results ?? []).map { $0.boundingBox.width }.max()
        onResult(widest.map(Double.init))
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
    private var calibrationEnds: Date?
    private var calibrationSamples: [Double] = []

    /// Input idle time before the camera starts watching.
    static let idleBeforeWatching: TimeInterval = 15

    private var timer: Timer?
    private var session: AVCaptureSession?
    private var sampler: FaceSampler?
    private let queue = DispatchQueue(label: "presence.camera")
    private var smoothedWidth: Double?
    private var noFaceSince: Date?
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
        smoothedWidth = nil
        noFaceSince = nil
        lastFaceWidth = nil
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
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard !asleep, cameraAuthorized else {
            if dimFactor != 1 || cameraRunning { reset() }
            return
        }
        // Using the keyboard or mouse means you are here: full brightness at once, and the camera rests.
        if idle < Self.idleBeforeWatching {
            if dimFactor != 1 || cameraRunning { reset() }
            return
        }
        // Another app (a video call, say) is using the camera: don't compete with it, and never dim during a call.
        if let device = Self.cameraDevice(), device.isInUseByAnotherApplication {
            if dimFactor != 1 || cameraRunning { reset() }
            return
        }
        if session == nil { startCamera() }
        let seconds = noFaceSince.map { Date().timeIntervalSince($0) } ?? 0
        let near = Defaults[.proximityNearFaceWidth]
        let target = PresenceDimming.factor(
            faceWidth: smoothedWidth, noFaceFor: seconds, near: near > 0 ? near : 0.25,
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
        guard let device = Self.cameraDevice(), let input = try? AVCaptureDeviceInput(device: device) else { return }
        let session = AVCaptureSession()
        session.sessionPreset = .low
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        let sampler = FaceSampler { [weak self] width in
            Task { @MainActor in self?.received(width) }
        }
        output.setSampleBufferDelegate(sampler, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        self.session = session
        self.sampler = sampler
        cameraRunning = true
        queue.async { session.startRunning() }
    }

    private func stopCamera() {
        guard let session else { return }
        self.session = nil
        sampler = nil
        cameraRunning = false
        queue.async { session.stopRunning() }
    }

    private func received(_ width: Double?) {
        guard session != nil else { return }
        if calibrating {
            if let width { calibrationSamples.append(width) }
            return
        }
        if let width {
            noFaceSince = nil
            lastFaceWidth = width
            smoothedWidth = PresenceDimming.smooth(previous: smoothedWidth, reading: width)
        } else {
            if noFaceSince == nil { noFaceSince = Date() }
            smoothedWidth = nil
            lastFaceWidth = nil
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
