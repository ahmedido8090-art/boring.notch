//
//  BuddySettingsView.swift
//  boringNotch
//

import Defaults
import SwiftUI

/// A small stage with the buddy walking about, used in Settings and the tour.
struct BuddyPreview: View {
    @StateObject private var box = BuddyOverlay.BrainBox()
    @Default(.buddyColor) private var colorHex
    @Default(.buddyAccessory) private var accessoryRaw
    @State private var confirmingReset = false
    /// Kept for callers; the stage is sized for the big buddy below.
    var height: CGFloat = 32

    private let stageHeight: CGFloat = 150
    private let drawRadius: CGFloat = 21

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            // The brain thinks in menu-bar units; keep him clear of the edges
            // at the larger drawing size.
            let world = BuddyWorld(mode: .roam, width: max(60, w - 90), height: 32, notchWidth: 0, clearance: 0,
                                   music: false, alert: false, curious: false, reacts: true, canHang: false)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let _ = box.brain.step(now: t, world: world)
                Canvas { ctx, _ in
                    var c = ctx
                    BuddyPainter.draw(
                        &c, brain: box.brain,
                        center: CGPoint(x: w / 2 + box.brain.x, y: stageHeight * 0.58), r: drawRadius,
                        body: BuddyColor.color(hex: colorHex),
                        accessory: BuddyAccessory(rawValue: accessoryRaw) ?? .none,
                        time: t, edgeY: nil
                    )
                }
                .contentShape(Rectangle())
                .onTapGesture { box.brain.poke(now: t, name: Defaults[.buddyName]) }
            }
        }
        .frame(height: stageHeight)
        .background(RoundedRectangle(cornerRadius: 12).fill(.black))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct BuddySettingsView: View {
    @Default(.buddyEnabled) private var enabled
    @Default(.buddyName) private var name
    @Default(.buddyColor) private var colorHex
    @Default(.buddyAccessory) private var accessoryRaw
    @State private var confirmingReset = false

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: BuddyColor.color(hex: colorHex)) },
            set: { colorHex = BuddyColor.hex(NSColor($0)) }
        )
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .buddyEnabled) { Text("Show the buddy") }
            } footer: {
                HelpText("A little potato that lives in your menu bar: he strolls along it, slips behind the notch, hangs from the bottom edge, naps at night and dances when music plays. Turn off “Roam the whole menu bar” to keep him on the notch only. Turning him off brings back the classic face (if enabled in Appearance).")
            }

            Section {
                BuddyPreview()
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: {
                Text("Preview")
            } footer: {
                HelpText("Click him to say hi.")
            }
            .opacity(enabled ? 1 : 0.45)

            Section {
                TextField("Name", text: $name)
                ColorPicker("Body colour", selection: colorBinding, supportsOpacity: false)
                Picker("Accessory", selection: $accessoryRaw) {
                    ForEach(BuddyAccessory.basics) { Text($0.label).tag($0.rawValue) }
                    ForEach(BuddyAccessory.games, id: \.self) { game in
                        Section(game) {
                            ForEach(BuddyAccessory.outfits(for: game)) { Text($0.label).tag($0.rawValue) }
                        }
                    }
                }
                Button("Reset look…") { confirmingReset = true }
                    .confirmationDialog("Reset the buddy's look?", isPresented: $confirmingReset) {
                        Button("Reset", role: .destructive) {
                            colorHex = Defaults.Keys.buddyColor.defaultValue
                            accessoryRaw = "none"
                            name = "Brotato"
                        }
                    } message: {
                        Text("Colour, outfit and name go back to the defaults.")
                    }
            } header: {
                Text("Look")
            }
            .disabled(!enabled)

            Section {
                Defaults.Toggle(key: .buddyMenuBar) { Text("Roam the whole menu bar") }
                Defaults.Toggle(key: .buddyReactsToEvents) { Text("React to events") }
                Defaults.Toggle(key: .buddyClickable) { Text("Click to interact") }
                Defaults.Toggle(key: .buddyReactsToApps) { Text("React to the app I'm using") }
            } header: {
                Text("Behaviour")
            } footer: {
                HelpText("Reacting means dancing to music, a startled jump at a notification, curiosity at a file being dragged near, and sleeping late at night.")
            }
            .disabled(!enabled)
        }
        .formStyle(.grouped)
        .navigationTitle("Buddy")
    }
}
