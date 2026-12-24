//
//  PCAutoQualityController.swift
//  boringNotch
//
//  Chooses the picture quality sent for the PC's screen: the setting itself, or, in Auto, the level AutoQuality settles on.
//

import Defaults
import Foundation

@MainActor
final class PCAutoQualityController {
    static let shared = PCAutoQualityController()
    private var model = AutoQuality()
    /// After a new stream starts, its first seconds are not representative (it waits for a key frame).
    private var ignoreUntil = 0.0
    private var lastUnderruns = 0

    /// What to ask the PC for right now.
    var effective: PCQuality {
        let choice = Defaults[.pcLinkQuality]
        return choice == .auto ? model.level : choice
    }

    /// A new viewing session starts in the middle and learns from there.
    func restart() {
        model.reset()
        lastUnderruns = PCAudioPlayer.shared.underrunCount
        ignoreUntil = ProcessInfo.processInfo.systemUptime + 4
    }

    /// Once a second from the renderer.
    func feed(_ stats: PCVideoRenderer.Stats) {
        guard Defaults[.pcLinkQuality] == .auto, ProcessInfo.processInfo.systemUptime >= ignoreUntil else { return }
        let expected = Double(model.level.framesPerSecond)
        let short = stats.fps > 0 && stats.fps < expected * 0.6
        // With sound on, queuing beyond the sound's cushion (less a margin) already counts as bad, and so does any second
        // in which the sound ran dry.
        let soundOn = Defaults[.pcLinkSound]
        let underruns = PCAudioPlayer.shared.underrunCount
        let stressed = soundOn && underruns > lastUnderruns
        lastUnderruns = underruns
        let limit = soundOn ? max(60, Defaults[.pcLinkSoundCushionMs] - 20) : AutoQuality.badAboveBaselineMs
        if model.feed(transitMs: stats.transitMs, fpsShort: short, stressed: stressed, badAboveMs: limit, at: ProcessInfo.processInfo.systemUptime) != nil {
            ignoreUntil = ProcessInfo.processInfo.systemUptime + 4
            PCLinkClient.shared.watchPC(true)  // a fresh stream at the new level
        }
    }
}
