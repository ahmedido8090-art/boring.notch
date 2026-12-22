//
//  BuddyBrain.swift
//  boringNotch
//
//  The buddy's behaviour: a tiny state machine that decides what the
//  Brotato-style character is doing (walking along the notch, sleeping,
//  hanging from the bottom edge, dancing…) and where he is. Everything is
//  driven by wall-clock time so it plays the same at any frame rate.
//

import AppKit
import Defaults
import Foundation
import SwiftUI

/// What is going on around the buddy this frame.
struct BuddyWorld: Equatable {
    enum Mode: Equatable {
        /// Idle notch: the ears are free, he roams there.
        case roam
        /// Something else (music…) owns the ears: he hangs from the bottom corner.
        case perch
    }

    var mode: Mode
    var width: CGFloat
    var height: CGFloat
    var notchWidth: CGFloat
    /// Space under the notch he has to hang below (visualizer bars).
    var clearance: CGFloat
    var music: Bool
    var alert: Bool
    var curious: Bool
    var reacts: Bool
    var canHang: Bool
    /// Seconds since the user last touched the mouse or keyboard.
    var userIdle: TimeInterval = 0
    /// What kind of app is in front (coding, reading…).
    var appMode: BuddyAppMode = .none
}

enum BuddyAppMode: Equatable { case none, coding, reading }

/// Watches the frontmost app and sorts it into something the buddy can act out.
@MainActor
final class BuddyAppWatcher {
    static let shared = BuddyAppWatcher()
    private(set) var mode: BuddyAppMode = .none
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        update(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.update(app) }
        }
    }

    private func update(_ app: NSRunningApplication?) {
        guard let app else { return }
        // Our own windows (settings…) don't change what he is doing.
        if app.bundleIdentifier == Bundle.main.bundleIdentifier { return }
        mode = Self.classify(bundle: app.bundleIdentifier ?? "", name: app.localizedName ?? "")
    }

    static func classify(bundle: String, name: String) -> BuddyAppMode {
        let b = bundle.lowercased(), n = name.lowercased()
        let codeBundles = ["com.microsoft.vscode", "com.apple.dt.xcode", "com.apple.terminal", "com.googlecode.iterm2",
                           "com.mitchellh.ghostty", "dev.warp.warp", "net.kovidgoyal.kitty", "org.alacritty",
                           "com.github.wez.wezterm", "dev.zed.zed", "com.panic.nova", "com.sublimetext",
                           "com.jetbrains.", "com.google.android.studio", "com.todesktop.230313mzl4w4u92",
                           "com.exafunction.windsurf", "com.vscodium", "com.apple.scripteditor"]
        let codeNames = ["visual studio code", "cursor", "windsurf", "xcode", "terminal", "iterm", "ghostty", "warp", "zed", "intellij", "pycharm", "webstorm", "android studio", "sublime", "vscodium"]
        if codeBundles.contains(where: { b.hasPrefix($0) }) || codeNames.contains(where: { n == $0 || n.hasPrefix($0 + " ") }) { return .coding }
        let readBundles = ["com.apple.preview", "com.apple.ibooksx", "com.amazon.kindle", "com.adobe.acrobat", "com.adobe.reader",
                           "net.sourceforge.skim-app", "org.zotero", "net.kovidgoyal.calibre", "com.apple.news"]
        let readNames = ["pdf", "acrobat", "kindle", "books", "preview", "skim", "zotero", "calibre", "readwise", "reeder"]
        if readBundles.contains(where: { b.hasPrefix($0) }) || b.contains("pdf") || readNames.contains(where: { n.contains($0) }) { return .reading }
        return .none
    }
}

final class BuddyBrain: @unchecked Sendable {
    enum Pose: Equatable {
        case stand, walk, sleep, wave, jump, hang, dance, gasp, peek
        case sit, ball, eat, stretch, spin, fish, read
        /// Typing on a little laptop (a code editor is in front).
        case code
        /// Picked up by the pointer.
        case held
        /// Everything on the list is done.
        case cheer
        /// A character outfit's signature move (see BuddySkins.swift).
        case ability
    }

    // Frame outputs.
    private(set) var pose: Pose = .stand
    /// Offset from the notch's centre line.
    private(set) var x: CGFloat = 0
    /// 0 = standing in the ear, 1 = hanging below the bottom edge.
    private(set) var hangBlend: CGFloat = 0
    /// Extra vertical lift (jumps), positive = up.
    private(set) var lift: CGFloat = 0
    private(set) var facing: CGFloat = 1
    private(set) var walkPhase: CGFloat = 0
    private(set) var bubble: String?
    private(set) var lookAtCenter = false
    /// 0 = standing in the bar, 1 = sitting on its bottom edge (legs dangling).
    private(set) var lowerBlend: CGFloat = 0
    private(set) var poseStart: TimeInterval = 0
    /// Body-centre y (from the bar's top) while he is being carried.
    private(set) var heldY: CGFloat = 0
    var isHeld: Bool { pose == .held }

    private var last: TimeInterval = 0
    private var until: TimeInterval = 0
    private var target: CGFloat = 0
    private var jumpStart: TimeInterval = -10
    private var bubbleUntil: TimeInterval = 0
    private var lastInteraction: TimeInterval = 0
    private var wantHang = false
    private var lastAlert = false
    private var lastCurious = false
    private var seeded = false
    private var mode: BuddyWorld.Mode = .roam

    private static let jumpLength: TimeInterval = 0.55

    // MARK: Input

    /// Everything on the task list is done.
    func celebrate() {
        say("🎉", now: last, seconds: 6)
        wantHang = false
        if !goOutThen(.cheer, seconds: 4.2) {
            set(.cheer, until: last + 4.2)
            lastCheerJump = last - 1
        }
    }

    private var nextAbilityAt: TimeInterval = 0
    private var skin: BuddyAccessory { BuddyAccessory(rawValue: Defaults[.buddyAccessory]) ?? .none }

    /// His outfit's signature move.
    func startAbility() {
        let s = skin
        guard s.abilityDuration > 0, pose != .held, pose != .sleep else { return }
        wantHang = false
        nextAbilityAt = last + Double.random(in: 14...26)
        let d = s.abilityDuration
        if !goOutThen(.ability, seconds: d) { set(.ability, until: last + d) }
    }

    /// Something landed on the notch: a file or a copy.
    func react(kind: String) {
        guard pose != .held else { return }
        wantHang = false
        lastInteraction = last
        switch kind {
        case "file":
            // Catches it and munches on it.
            say("nom!", now: last, seconds: 2.4)
            if !goOutThen(.eat, seconds: 2.6) { set(.eat, until: last + 2.6) }
        default:
            say("📋", now: last, seconds: 1.8)
            startJump(last)
            if !goOutThen(.jump, seconds: 0.8) { set(.jump, until: last + 0.8) }
        }
    }

    func beginHold(x newX: CGFloat, y: CGFloat) {
        wantHang = false
        pendingHang = false
        pendingPeek = false
        x = newX
        heldY = y
        set(.held, until: .greatestFiniteMagnitude)
        say("!", now: last, seconds: 0.8)
    }

    func moveHold(x newX: CGFloat, y: CGFloat) {
        if abs(newX - x) > 0.5 { facing = newX > x ? 1 : -1 }
        x = newX
        heldY = y
    }

    /// Let go. `hangs` = dropped just under the bar, so he grabs its edge.
    func endHold(world: BuddyWorld, hangs: Bool) {
        let r = radius(for: world)
        let notchHalf = world.notchWidth / 2
        // Not behind the notch.
        if abs(x) < notchHalf + r * 2 { x = (x < 0 ? -1 : 1) * (notchHalf + r * 2.2) }
        lastInteraction = last
        nextActivityAt = last + 15
        if hangs && world.canHang {
            wantHang = true
            hangBlend = 1
            set(.hang, until: last + Double.random(in: 5...8))
        } else {
            hangBlend = 0
            lowerBlend = 0
            startJump(last)
            set(.stand, until: last + 2.5)
        }
    }


    func debugForce(_ name: String, seconds: TimeInterval) {
        let map: [String: Pose] = ["sleep": .sleep, "read": .read, "fish": .fish, "sit": .sit, "ball": .ball, "eat": .eat, "stretch": .stretch, "spin": .spin, "hang": .hang, "dance": .dance, "code": .code, "ability": .ability]
        guard let p = map[name] else { return }
        if p == .sleep { debugKeepAsleepUntil = last + 25 }
        if p == .hang { wantHang = true; set(p, until: last + seconds); return }
        if p == .sleep { goToNotchThenSleep(); return }
        if p == .ability { startAbility(); return }
        if !goOutThen(p, seconds: seconds) { set(p, until: last + seconds) }
    }

    /// A click on the buddy.
    func poke(now: TimeInterval, name: String) {
        lastInteraction = now
        let roll = Int.random(in: 0..<3)
        if pose == .sleep {
            say("!", now: now, seconds: 1)
            startJump(now)
            if !goOutThen(.stand, seconds: 1.2) { set(.stand, until: now + 1.2) }
        } else if roll == 0 {
            say("♥", now: now, seconds: 1.6)
            startJump(now)
            set(.wave, until: now + 1.6)
        } else if roll == 1 {
            say(name, now: now, seconds: 1.8)
            set(.wave, until: now + 1.8)
        } else if skin.abilityDuration > 0 {
            startAbility()
        } else {
            say("✦", now: now, seconds: 1.3)
            startJump(now)
            set(.jump, until: now + 0.7)
        }
    }

    // MARK: Step

    func step(now: TimeInterval, world: BuddyWorld) {
        let dt = last == 0 ? 0.016 : min(max(now - last, 0), 0.1)
        last = now
        if !seeded, world.mode == .roam, world.width / 2 - world.notchWidth / 2 < radius(for: world) * 3.2 {
            // The ears are still growing out of the notch: wait, or he would
            // be placed (and clamped) inside it and never seen.
            return
        }
        if !seeded {
            seeded = true
            lastInteraction = now
            x = world.mode == .roam ? -(world.width / 2) + 14 : world.width / 2 - 14
            set(.stand, until: now + 1)
        }

        if mode != world.mode {
            mode = world.mode
            hangBlend = world.mode == .perch ? 1 : 0
            set(world.mode == .perch ? .hang : .stand, until: now + 1)
        }

        let r = radius(for: world)
        let half = world.width / 2
        let minX = -half + r * 1.95 + 2
        let maxX = half - r * 1.95 - 2

        // Nobody around for 10 seconds: lie down. Any activity wakes him.
        cachedNotchHalf = world.notchWidth / 2
        cachedR = radius(for: world)
        if world.userIdle >= 10, pose != .sleep, pose != .hang, pose != .held, !world.alert {
            // Walk to a bed just beside the notch (left or right) and lie down.
            if abs(x - bedSpot()) < 1, pose != .walk {
                x = bedSpot()
                lieDown()
            } else if pendingPose?.0 != .sleep {
                goToNotchThenSleep()
            }
        } else if world.userIdle < 1.5, pendingPose?.0 == .sleep, now > debugKeepAsleepUntil {
            // Changed his mind on the way to bed.
            pendingPose = nil
            if !goOutThen(.stand, seconds: 2) { set(.stand, until: now + 2) }
        } else if pose == .sleep, world.userIdle < 1.5, now > debugKeepAsleepUntil {
            say("!", now: now, seconds: 1.0)
            startJump(now)
            lastInteraction = now
            if !goOutThen(.stand, seconds: 2.5) { set(.stand, until: now + 2.5) }
            nextActivityAt = now + 20
        }

        // Reactions come first.
        if world.reacts, pose != .held {
            if world.alert, !lastAlert {
                say("!", now: now, seconds: 1.4)
                startJump(now)
                set(world.mode == .roam ? .gasp : .hang, until: now + 1.4)
            }
            if world.curious, !lastCurious, world.mode == .roam {
                say("?", now: now, seconds: 1.8)
                startJump(now)
                set(.gasp, until: now + 1.6)
            }
        }
        lastAlert = world.alert
        lastCurious = world.curious

        if pose == .held {
            x = min(max(x, minX), maxX)
            walkPhase += CGFloat(dt) * 7
            lift = 0
            return
        }
        if pose == .cheer {
            if now - lastCheerJump > 0.62 { startJump(now); lastCheerJump = now }
            if now > until { set(.stand, until: now + 3); nextActivityAt = now + 20 }
        }

        appReaction(now: now, world: world)

        switch world.mode {
        case .perch:
            perchStep(now: now, dt: dt, world: world, maxX: maxX)
        case .roam:
            roamStep(now: now, dt: dt, world: world, minX: minX, maxX: maxX, r: r)
        }

        // Jump arc.
        let jt = now - jumpStart
        lift = jt >= 0 && jt < Self.jumpLength
            ? CGFloat(sin(jt / Self.jumpLength * .pi)) * r * 1.6
            : 0
        if bubble != nil, now > bubbleUntil { bubble = nil }
    }

    /// Acts out the app in front: codes in editors, reads in PDF/book apps.
    private func appReaction(now: TimeInterval, world: BuddyWorld) {
        let mode: BuddyAppMode = (Defaults[.buddyReactsToApps] && world.mode == .roam) ? world.appMode : .none
        if mode != seenAppMode { seenAppMode = mode; appModeSince = now }
        let wanted: Pose? = mode == .coding ? .code : (mode == .reading ? .read : nil)

        // He is already acting it out: stay until the app changes.
        if appDriven {
            if pose != .code && pose != .read { appDriven = false }
            else if pose != wanted {
                appDriven = false
                set(.stand, until: now + 1.5)
            } else { until = .greatestFiniteMagnitude }
            return
        }
        guard let wanted, now - appModeSince > 2.5, now - lastInteraction > 4, pendingPose == nil else { return }
        if pose == wanted { appDriven = true; until = .greatestFiniteMagnitude; return }
        let busy: [Pose] = [.sleep, .held, .hang, .cheer, .gasp, .jump, .dance, .ability]
        guard !busy.contains(pose), world.userIdle < 10, !world.alert else { return }
        if inNotchZone {
            if pose != .walk { _ = goOutThen(wanted, seconds: .greatestFiniteMagnitude) }
            return
        }
        guard pose != .walk else { return }
        set(wanted, until: .greatestFiniteMagnitude)
        appDriven = true
    }
    private var seenAppMode: BuddyAppMode = .none
    private var appModeSince: TimeInterval = 0
    private var appDriven = false

    private func perchStep(now: TimeInterval, dt: TimeInterval, world: BuddyWorld, maxX: CGFloat) {
        // Settle in the bottom-right corner; dance while music plays.
        let home = maxX
        x += (home - x) * min(1, CGFloat(dt) * 4)
        hangBlend += (1 - hangBlend) * min(1, CGFloat(dt) * 6)
        facing = -1
        lowerBlend = 0
        if now > until {
            set(world.music && world.reacts ? .dance : .hang, until: now + 0.5)
        } else if pose == .hang, world.music, world.reacts {
            set(.dance, until: now + 0.5)
        } else if pose == .dance, !world.music {
            set(.hang, until: now + 0.5)
        }
    }

    private func roamStep(now: TimeInterval, dt: TimeInterval, world: BuddyWorld, minX: CGFloat, maxX: CGFloat, r: CGFloat) {
        let notchHalf = world.notchWidth / 2
        lookAtCenter = pose == .peek || pose == .gasp && world.curious

        let lowerGoal: CGFloat = (pose == .sit || pose == .fish) && world.canHang ? 1 : 0
        lowerBlend += (lowerGoal - lowerBlend) * min(1, CGFloat(dt) * 5)
        if abs(lowerGoal - lowerBlend) < 0.01 { lowerBlend = lowerGoal }

        // Hang transition runs on its own clock.
        let hangGoal: CGFloat = (wantHang && world.canHang) ? 1 : 0
        hangBlend += (hangGoal - hangBlend) * min(1, CGFloat(dt) * 5)
        if abs(hangGoal - hangBlend) < 0.01 { hangBlend = hangGoal }
        if !world.canHang, wantHang { wantHang = false }

        // He must never loiter behind the notch (it hides him completely). That
        // happened when the ear shrank/grew under him (hover, music, the width
        // animating) and left him clamped in the middle. Once the ears have
        // room again, get him out — or slide his bed out with him.
        let hiddenZone = notchHalf + r * 1.2
        let earRoom = world.width / 2 - notchHalf
        if abs(x) < hiddenZone, earRoom > r * 3.2, pose != .held, pose != .peek, pose != .walk, hangBlend < 0.5 {
            let side: CGFloat = x < 0 ? -1 : (x > 0 ? 1 : (facing < 0 ? -1 : 1))
            if pose == .sleep {
                x += (bedSpot() - x) * min(1, CGFloat(dt) * 6)
            } else {
                pendingPose = nil
                target = side * (hiddenZone + r * 1.2)
                facing = side
                set(.walk, until: .greatestFiniteMagnitude)
            }
        }

        switch pose {
        case .walk:
            let inCenter = abs(x) < notchHalf + r * 0.3
            let speed: CGFloat = inCenter ? 62 : (world.width > 900 ? 34 : 20)
            let delta = target - x
            if abs(delta) <= speed * CGFloat(dt) + 0.2 {
                x = target
                finishAction(now: now, world: world, minX: minX, maxX: maxX, r: r)
            } else {
                let dir: CGFloat = delta > 0 ? 1 : -1
                x += dir * speed * CGFloat(dt)
                facing = dir
                walkPhase += CGFloat(dt) * (inCenter ? 16 : 9)
            }
        case .hang:
            // Swings gently; may wander along the edge.
            if now > until { finishAction(now: now, world: world, minX: minX, maxX: maxX, r: r) }
        case .cheer:
            break
        default:
            if now > until { finishAction(now: now, world: world, minX: minX, maxX: maxX, r: r) }
        }
        // While the ears are still narrow (notch growing back) keep his place
        // rather than squashing him into the notch.
        if world.width / 2 - notchHalf > r * 3.2 { x = min(max(x, minX), maxX) }
    }

    /// Picks the next thing to do.
    private func finishAction(now: TimeInterval, world: BuddyWorld, minX: CGFloat, maxX: CGFloat, r: CGFloat) {
        let notchHalf = world.notchWidth / 2

        if pose == .hang, wantHang {
            // Let go and drop back into the ear.
            wantHang = false
            set(.stand, until: now + 0.8)
            return
        }

        var options: [(Int, () -> Void)] = []
        let canAct = now >= nextActivityAt
        let activity: (@escaping () -> Void) -> () -> Void = { body in
            return {
                self.nextActivityAt = now + Double.random(in: 30...55)
                body()
            }
        }
        options.append((40, { self.set(.stand, until: now + Double.random(in: 5...11)); self.facing = [-1, 1].randomElement()! }))
        options.append((26, {
            // Stay in the ear we are in.
            let leftEar = self.x < 0
            let lo = leftEar ? minX : notchHalf + r * 1.5
            let hi = leftEar ? -notchHalf - r * 1.5 : maxX
            guard hi > lo else { return self.set(.stand, until: now + 2) }
            self.target = CGFloat.random(in: lo...hi)
            self.set(.walk, until: now + 60)
        }))
        options.append((2, {
            // Rarely: cross behind the notch to the other ear. He walks
            // straight through (fast in the middle) and never stops inside.
            let toRight = self.x < 0
            let lo = toRight ? notchHalf + r * 1.5 : minX
            let hi = toRight ? maxX : -notchHalf - r * 1.5
            guard hi > lo else { return self.set(.stand, until: now + 2) }
            self.target = CGFloat.random(in: lo...hi)
            self.set(.walk, until: now + 60)
        }))
        if skin.abilityDuration > 0, now >= nextAbilityAt, world.alert == false {
            options.append((22, { self.startAbility() }))
        }
        if canAct {
            options.append((8, activity {
                // Peek out from behind the notch.
                let side: CGFloat = self.x < 0 ? -1 : 1
                self.target = side * (notchHalf + r * 0.55)
                self.facing = -side
                self.set(.walk, until: now + 60)
                self.pendingPeek = true
            }))
            options.append((5, activity { self.startJump(now); self.set(.jump, until: now + 0.7) }))
            options.append((5, activity { self.set(.wave, until: now + 2.0) }))
            if world.music && world.reacts {
                options.append((30, activity { self.set(.dance, until: now + Double.random(in: 6...10)) }))
            }
            if world.canHang {
                options.append((7, activity {
                    // Walk to a nearby spot first, then climb down — never a jump cut.
                    var t = min(max(self.x + CGFloat.random(in: -260...260), minX), maxX)
                    let keepOut = notchHalf + r * 3
                    if abs(t) < keepOut { t = (t < 0 ? -1 : 1) * keepOut }
                    self.target = t
                    self.pendingHang = true
                    self.set(.walk, until: now + 60)
                }))
                options.append((9, activity { self.set(.sit, until: now + Double.random(in: 8...14)) }))
                options.append((5, activity { self.set(.fish, until: now + Double.random(in: 14...20)) }))
            }
            options.append((7, activity { self.set(.ball, until: now + Double.random(in: 6...9)) }))
            options.append((6, activity { self.set(.eat, until: now + Double.random(in: 5...7)) }))
            options.append((5, activity { self.set(.stretch, until: now + 2.6) }))
            options.append((4, activity { self.startJump(now); self.set(.spin, until: now + 1.15) }))
            options.append((5, activity { self.set(.read, until: now + Double.random(in: 8...13)) }))
        }
        if pose == .walk, let (p, seconds) = pendingPose {
            pendingPose = nil
            set(p, until: seconds == .greatestFiniteMagnitude ? seconds : now + seconds)
            if p == .sleep { facing = x < 0 ? -1 : 1 }
            if p == .code || p == .read { appDriven = true }
            if p == .cheer { startJump(now); lastCheerJump = now }
            return
        }
        if pose == .walk, pendingHang {
            pendingHang = false
            wantHang = true
            set(.hang, until: now + Double.random(in: 5...9))
            return
        }
        if pose == .walk, pendingPeek {
            pendingPeek = false
            set(.peek, until: now + Double.random(in: 2.5...4.5))
            return
        }
        pendingPeek = false

        let total = options.reduce(0) { $0 + $1.0 }
        var roll = Int.random(in: 0..<total)
        for (weight, action) in options {
            if roll < weight { action(); return }
            roll -= weight
        }
    }

    private var pendingPeek = false
    /// Fancy activities are spaced out so he is calm most of the time.
    private var nextActivityAt: TimeInterval = 0
    private var lastCheerJump: TimeInterval = -10
    private var debugKeepAsleepUntil: TimeInterval = 0
    private var cachedNotchHalf: CGFloat = 0
    private var cachedR: CGFloat = 8
    private var pendingPose: (Pose, TimeInterval)?

    private var zone: CGFloat { cachedNotchHalf + cachedR * 2 }
    private var inNotchZone: Bool { abs(x) < zone }

    /// If he is hidden behind the notch, walk out first and then do `pose`.
    private func goOutThen(_ pose: Pose, seconds: TimeInterval) -> Bool {
        guard inNotchZone else { return false }
        let side: CGFloat = x < 0 ? -1 : 1
        target = side * (zone + cachedR * 0.8)
        facing = side
        pendingPose = (pose, seconds)
        set(.walk, until: .greatestFiniteMagnitude)
        return true
    }
    /// Where his bed stands: next to the notch on whichever side he is nearer.
    private func bedSpot() -> CGFloat {
        let side: CGFloat = x < 0 ? -1 : (x > 0 ? 1 : (facing < 0 ? -1 : 1))
        return side * (cachedNotchHalf + cachedR * 2.7 + 2)
    }
    private func lieDown() {
        // Headboard on the side away from the notch.
        facing = x < 0 ? -1 : 1
        set(.sleep, until: .greatestFiniteMagnitude)
        wantHang = false
    }

    /// Bed time: walk to the bed beside the notch, then lie down there.
    private func goToNotchThenSleep() {
        if abs(x - bedSpot()) < 1, pose != .walk {
            x = bedSpot()
            lieDown()
            return
        }
        target = bedSpot()
        facing = target > x ? 1 : -1
        pendingPose = (.sleep, .greatestFiniteMagnitude)
        wantHang = false
        set(.walk, until: .greatestFiniteMagnitude)
    }
    private var pendingHang = false

    private func set(_ new: Pose, until time: TimeInterval) {
        pose = new
        poseStart = last
        until = time
    }

    private func startJump(_ now: TimeInterval) { jumpStart = now }

    private func say(_ text: String, now: TimeInterval, seconds: TimeInterval) {
        bubble = text
        bubbleUntil = now + seconds
    }

    func radius(for world: BuddyWorld) -> CGFloat {
        min(max((world.height - 4) / 3.1, 5), 9)
    }
}
