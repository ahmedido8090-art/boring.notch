//
//  VisualizerSettingsView.swift
//  boringNotch
//
//  Settings for the spectrum visualizer that hangs below the closed notch.
//

import Defaults
import SwiftUI

struct VisualizerSettingsView: View {
    @Default(.showNotchVisualizer) private var showNotchVisualizer
    @Default(.realtimeAudioWaveform) private var realtimeAudioWaveform
    @Default(.notchVisualizerStyle) private var style
    @Default(.notchVisualizerSensitivity) private var sensitivity
    @Default(.notchVisualizerAlbumColors) private var albumColors
    @Default(.notchVisualizerLyrics) private var lyricsEnabled
    @Default(.notchVisualizerLyricStyle) private var lyricStyle
    @Default(.notchVisualizerAutoStyle) private var autoStyle
    @Default(.notchVisualizerAutoStyles) private var allowedStyles
    @Default(.notchVisualizerSongStyles) private var songStyles
    @Default(.notchVisualizerBeatPulse) private var beatPulse
    @Default(.performanceMode) private var performanceMode
    @Default(.notchVisualizerPerAppStyle) private var perAppStyle
    @Default(.notchVisualizerAppStyles) private var appStyles
    @ObservedObject private var music = MusicManager.shared
    @StateObject private var cost = AppCostMonitor()

    /// The style picker edits the playing app's own style when "remember per app" is on.
    private var styleBinding: Binding<NotchVisualizerStyle> {
        Binding {
            if perAppStyle, let bundle = music.bundleIdentifier, let raw = appStyles[bundle], let own = NotchVisualizerStyle(rawValue: raw) { return own }
            return style
        } set: { newValue in
            if perAppStyle, let bundle = music.bundleIdentifier { appStyles[bundle] = newValue.rawValue } else { style = newValue }
        }
    }

    private var supported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showNotchVisualizer) {
                    SettingLabel("Show audio visualizer under the notch", info: "Reacts to the music while the notch is closed.")
                }
                .disabled(!supported)

                if !supported {
                    Text("Requires macOS 14.2 or later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if showNotchVisualizer && !realtimeAudioWaveform {
                    // The visualizer is fed by real-time capture; offer the switch right here.
                    Defaults.Toggle(key: .realtimeAudioWaveform) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Turn on real-time audio", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("The visualizer needs real-time audio capture (also in Media). Requires audio capture permission.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Group {
                Section {
                    Picker("Style", selection: styleBinding) {
                        ForEach(NotchVisualizerStyle.allCases) { style in
                            Text(style.localizedName).tag(style)
                        }
                    }
                    .disabled(autoStyle)
                    Defaults.Toggle(key: .notchVisualizerPerAppStyle) {
                        SettingLabel("Remember a style per music app", info: "Pick a style while an app is playing and it's used whenever that app plays, for example liquid for Apple Music and bars for Spotify.")
                    }
                    Defaults.Toggle(key: .notchVisualizerAutoStyle) {
                        SettingLabel("Pick the style from the music", info: "Weighs the sound, the tempo and what the cover looks like, and settles on a look after about 15 seconds. After a drop it switches to a punchier style for a while, then returns. Every song remembers its look, so it opens that way next time. Only the styles ticked below are used.")
                    }
                    if autoStyle {
                        DisclosureGroup("Styles auto can pick") {
                            ForEach(NotchVisualizerStyle.allCases) { option in
                                Toggle(option.localizedName, isOn: Binding(
                                    get: { allowedStyles.contains(option.rawValue) },
                                    set: { on in
                                        var set = Set(allowedStyles)
                                        if on { set.insert(option.rawValue) } else if set.count > 1 { set.remove(option.rawValue) }
                                        allowedStyles = NotchVisualizerStyle.allCases.map(\.rawValue).filter(set.contains)
                                    }))
                            }
                        }
                        HStack {
                            Text("Songs remembered: \(songStyles.count)").foregroundStyle(.secondary)
                            Spacer()
                            Button("Forget them") { songStyles = [] }.disabled(songStyles.isEmpty)
                        }
                        .font(.caption)
                    }
                    Defaults.Toggle(key: .notchVisualizerMirrored) {
                        Text("Mirror (bass in the middle)")
                    }
                    Defaults.Toggle(key: .notchVisualizerPeakCaps) {
                        Text("Peak caps")
                    }
                } header: {
                    Text("Look")
                }

                Section {
                    Defaults.Toggle(key: .notchVisualizerAlbumColors) {
                        Text("Use album art colours")
                    }
                    Defaults.Toggle(key: .notchVisualizerArtBars) {
                        SettingLabel("Show the cover through the bars", info: "The blurred album art fills the bars, so the visualizer looks like a slice of the cover.")
                    }
                    .disabled(!albumColors)
                    Defaults.Toggle(key: .notchVisualizerCoverGlow) {
                        SettingLabel("Cover glow behind the bars", info: "A faint, blurred copy of the cover lights up behind the bars and brightens on the beat.")
                    }
                    .disabled(!albumColors)
                    Defaults.Toggle(key: .notchVisualizerColorMotion) {
                        SettingLabel("Colours move with the music", info: "The hue sways with loudness and shifts on the beat.")
                    }
                    .disabled(!albumColors)
                } header: {
                    Text("Colour")
                }

                Section {
                    DisclosureGroup("Motion") {
                    LabeledContent("Sensitivity") {
                        HStack {
                            Text("Calm").font(.caption).foregroundStyle(.secondary)
                            Slider(value: $sensitivity, in: 0...1)
                            Text("Lively").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Defaults.Toggle(key: .notchVisualizerBeatPulse) {
                        Text("Pulse on the beat")
                    }
                    Defaults.Toggle(key: .notchVisualizerTempoPulse) {
                        SettingLabel("Keep the rhythm between hits", info: "Learns the tempo so the pulse carries on through quiet or masked beats.")
                    }
                    .disabled(!beatPulse)
                    Defaults.Toggle(key: .notchVisualizerDropBurst) {
                        SettingLabel("Burst on drops", info: "A bigger flash when a breakdown explodes back into the track.")
                    }
                    .disabled(!beatPulse)
                    Defaults.Toggle(key: .notchVisualizerIdleMotion) {
                        SettingLabel("Gentle ripple in silence", info: "During a silent intro or gap the bars drift slowly instead of going flat. It stops after about 25 seconds and never runs in battery saver.")
                    }
                    Defaults.Toggle(key: .notchVisualizerBreathing) {
                        SettingLabel("Notch breathes with the beat", info: "The notch swells slightly on strong beats.")
                    }
                    }
                }

                Section {
                    DisclosureGroup("Lyrics") {
                    Defaults.Toggle(key: .notchVisualizerLyrics) {
                        SettingLabel("Show lyrics in the visualizer", info: "Synced lyrics appear between the bars. Songs without timed lyrics keep the full visualizer.")
                    }
                    Group {
                        Picker("Lyric style", selection: $lyricStyle) {
                            ForEach(NotchLyricStyle.allCases) { style in
                                Text(style.localizedName).tag(style)
                            }
                        }
                        Defaults.Toggle(key: .notchVisualizerLyricAlbumColor) {
                            Text("Album colour text")
                        }
                    }
                    .disabled(!lyricsEnabled)
                        HelpText("Karaoke fills word by word. Lyrics you've played before are kept on this Mac, so they show instantly and work offline.")
                    }
                }

                Section {
                    DisclosureGroup("Ambient") {
                    Defaults.Toggle(key: .notchVisualizerEdgeGlow) {
                        SettingLabel("Glow along the top of the screen", info: "A soft glow in the album's colours that follows the beat. Off with Reduce Motion or the battery saver, and it can't flash more than about 3 times a second.")
                    }
                    Defaults.Toggle(key: .notchVisualizerGlowAllScreens) {
                        Text("Show on every display")
                    }
                    }
                }
            }
            .disabled(!showNotchVisualizer || !supported)

            Section {
                Picker("Animation", selection: $performanceMode) {
                    ForEach(PerformanceMode.allCases) { Text($0.localizedName).tag($0) }
                }
                LabeledContent("Right now") {
                    Text("\(cost.cpuPercent.formatted(.number.precision(.fractionLength(1))))% CPU · \(Int(cost.memoryMB)) MB")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .onAppear { cost.start() }
                .onDisappear { cost.stop() }
            } header: {
                Text("Performance")
            } footer: {
                HelpText("Battery saver runs the animations at 30 fps and turns the glow off. Automatic switches it on while you're on battery, in Low Power Mode or when the Mac runs hot. Audio capture also pauses while the displays sleep or the screen is locked.")
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Visualizer")
    }
}
