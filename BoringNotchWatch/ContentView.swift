//
//  ContentView.swift
//  BoringNotchWatch
//

import SwiftUI
import WatchKit

struct ContentView: View {
    @EnvironmentObject private var client: MacClient
    @State private var address = ""
    @State private var typed = ""

    var body: some View {
        switch client.phase {
        case .needsSetup(let problem):
            ScrollView {
                VStack(spacing: 8) {
                    Text("Connect to your Mac").font(.headline)
                    Text("On the Mac: Settings → Extras → Apple Watch.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    TextField("Mac address", text: $address)
                    TextField("6-digit code", text: $typed)
                    if let problem { Text(problem).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    Button("Connect") { client.connect(address: address, code: typed) }
                        .disabled(address.isEmpty || typed.filter(\.isNumber).count != 6)
                }
            }
            .onAppear { address = client.address }
        case .offline(let message):
            VStack(spacing: 8) {
                ProgressView()
                Text(message).font(.caption2).multilineTextAlignment(.center)
                Button("Set up again") { client.forget() }
            }
        case .connected:
            // Swipe up and down between the pages.
            TabView {
                NowPlayingView()
                ClickerPage()
                TasksPage()
                ClipboardPage()
                SendPage()
                MacPage()
            }
            .tabViewStyle(.verticalPage)
        }
    }
}

/// The cover's colour, lifted if it is too dark to read as a colour on black.
func coverColor(_ rgb: [Double]?) -> Color? {
    guard let rgb, rgb.count == 3 else { return nil }
    let peak = max(rgb[0], rgb[1], rgb[2], 0.001)
    let lift = peak < 0.55 ? 0.55 / peak : 1
    return Color(red: min(1, rgb[0] * lift), green: min(1, rgb[1] * lift), blue: min(1, rgb[2] * lift))
}

struct NowPlayingView: View {
    @EnvironmentObject private var client: MacClient

    var body: some View {
        let state = client.nowPlaying
        let tint = coverColor(state.color) ?? .pink
        VStack(spacing: 4) {
            if state.title.isEmpty {
                Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
                Text("Nothing playing").font(.footnote)
            } else {
                HStack(spacing: 6) {
                    EqualizerBars(playing: state.isPlaying, tint: tint)
                    Text(state.artist).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Text(state.title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                    .id(state.title)
                    .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .opacity))
                LyricLine(text: state.lyric, tint: tint)
                if state.duration > 0 {
                    ProgressTicker(state: state, since: client.nowPlayingAt, tint: tint)
                }
            }
            HStack(spacing: 16) {
                control("backward.fill", .previous, tint: tint)
                PlayButton(playing: state.isPlaying, tint: tint) { tap(.togglePlay) }
                control("forward.fill", .next, tint: tint)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 4)
        .animation(.spring(duration: 0.45, bounce: 0.25), value: state.title)
        // The page takes the cover's colour: a wash from the top fading to black, with a slow glow drifting through it.
        .containerBackground(for: .tabView) { LivelyBackground(tint: tint, playing: state.isPlaying) }
    }

    private func tap(_ command: WatchProtocol.Command) {
        WKInterfaceDevice.current().play(.click)
        client.send(command)
    }

    private func control(_ symbol: String, _ command: WatchProtocol.Command, tint: Color) -> some View {
        Button { tap(command) } label: {
            Image(systemName: symbol).font(.body).foregroundStyle(.white)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(command.rawValue)
    }
}

/// Shrinks a little under the finger, then springs back.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.5), value: configuration.isPressed)
    }
}

/// Play/pause that breathes while the music plays.
struct PlayButton: View {
    let playing: Bool
    let tint: Color
    let action: () -> Void
    @State private var breathe = false

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.title2)
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .padding(10)
                .background(Circle().fill(tint.opacity(0.22)))
                .overlay(Circle().stroke(tint.opacity(playing ? 0.55 : 0.2), lineWidth: 1.5))
                .scaleEffect(playing && breathe ? 1.07 : 1)
        }
        .buttonStyle(PressScaleStyle())
        .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: breathe)
        .onAppear { breathe = true }
    }
}

/// Five little bars that dance while playing and settle flat when paused. (There is no audio on the watch, so
/// they move to a pattern; they show that it is playing, not the actual spectrum.)
struct EqualizerBars: View {
    let playing: Bool
    let tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !playing)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<5, id: \.self) { i in
                    let phase = Double(i) * 1.3
                    let height = playing ? 4 + 8 * abs(sin(t * (2.2 + Double(i) * 0.55) + phase)) : 3
                    Capsule().fill(tint).frame(width: 2.5, height: height)
                }
            }
            .frame(height: 12, alignment: .bottom)
        }
        .animation(.easeOut(duration: 0.3), value: playing)
    }
}

/// The current lyric, sliding up as each new line arrives.
struct LyricLine: View {
    let text: String?
    let tint: Color

    var body: some View {
        ZStack {
            if let text {
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .id(text)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)))
            }
        }
        .frame(minHeight: text == nil ? 0 : 30)
        .animation(.spring(duration: 0.4, bounce: 0.15), value: text)
    }
}

/// Progress that keeps moving between the Mac's updates, with the times at each end.
struct ProgressTicker: View {
    let state: WatchProtocol.NowPlaying
    let since: Date
    let tint: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let drift = state.isPlaying ? timeline.date.timeIntervalSince(since) : 0
            let elapsed = min(state.duration, max(0, state.elapsed + drift))
            VStack(spacing: 1) {
                ProgressView(value: elapsed, total: state.duration).tint(tint)
                HStack {
                    Text(Self.clock(elapsed))
                    Spacer()
                    Text("-" + Self.clock(state.duration - elapsed))
                }
                .font(.system(size: 9, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    static func clock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }
}

/// The cover colour as a wash, with two soft blobs of it slowly drifting. They stop when the music does.
struct LivelyBackground: View {
    let tint: Color
    let playing: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [tint.opacity(0.5), tint.opacity(0.14), .black], startPoint: .top, endPoint: .bottom)
            TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !playing)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                GeometryReader { proxy in
                    ZStack {
                        blob(size: proxy.size.width * 0.9, x: sin(t * 0.35) * 0.3, y: -0.35 + cos(t * 0.27) * 0.12, proxy: proxy)
                        blob(size: proxy.size.width * 0.7, x: cos(t * 0.3 + 1) * 0.35, y: 0.1 + sin(t * 0.22) * 0.15, proxy: proxy)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.8), value: tint)
    }

    private func blob(size: CGFloat, x: Double, y: Double, proxy: GeometryProxy) -> some View {
        Circle()
            .fill(tint.opacity(0.35))
            .frame(width: size, height: size)
            .blur(radius: 28)
            .position(x: proxy.size.width / 2 + CGFloat(x) * proxy.size.width, y: proxy.size.height / 2 + CGFloat(y) * proxy.size.height)
    }
}

// MARK: Clicker

struct ClickerPage: View {
    @EnvironmentObject private var client: MacClient
    @State private var crown = 0.0
    @State private var lastDetent = 0

    var body: some View {
        VStack(spacing: 8) {
            Text("Slides").font(.headline)
            HStack(spacing: 10) {
                Button { client.slide(next: false) } label: { Image(systemName: "chevron.left").font(.title3).frame(maxWidth: .infinity) }
                Button { client.slide(next: true) } label: { Image(systemName: "chevron.right").font(.title3).frame(maxWidth: .infinity) }
                    .tint(.blue)
            }
            .frame(height: 52)
            Text("Or turn the Digital Crown").font(.system(size: 10)).foregroundStyle(.secondary)
            if let toast = client.toast { Text(toast).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center) }
        }
        .focusable()
        // One notch of the Crown is one slide, so a fast spin can't skip through the whole deck by accident.
        .digitalCrownRotation($crown, from: -1000, through: 1000, by: 1, sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, value in
            let detent = Int(value.rounded())
            guard detent != lastDetent else { return }
            client.slide(next: detent > lastDetent)
            lastDetent = detent
        }
    }
}

// MARK: Clipboard

struct ClipboardPage: View {
    @EnvironmentObject private var client: MacClient
    @State private var open: String?

    var body: some View {
        List {
            if client.clipboardOff {
                Text("Turn on \"Show my clipboard on the watch\" in Boring Notch → Settings → Extras.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if client.clips.isEmpty {
                Text("Nothing copied yet").foregroundStyle(.secondary)
            }
            ForEach(client.clips) { clip in
                Button { open = open == clip.id ? nil : clip.id } label: {
                    Text(clip.text).font(.caption).lineLimit(open == clip.id ? nil : 2).multilineTextAlignment(.leading)
                }
            }
        }
        .navigationTitle("Clipboard")
        // Only asks the Mac while this page is on screen.
        .task {
            while !Task.isCancelled {
                await client.refreshClips()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

// MARK: Tasks

struct TasksPage: View {
    @EnvironmentObject private var client: MacClient
    @State private var newTask = ""

    var body: some View {
        List {
            Section {
                TextField("Add a task", text: $newTask)
                    .submitLabel(.done)
                    .onSubmit {
                        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
                        newTask = ""
                        if !title.isEmpty { client.addTask(title) }
                    }
            }
            Section("Today") {
                if client.tasks.isEmpty {
                    Text("Nothing planned").foregroundStyle(.secondary)
                }
                ForEach(client.tasks) { task in
                    Button { client.toggle(task) } label: {
                        Label {
                            Text(task.title).strikethrough(task.done).foregroundStyle(task.done ? .secondary : .primary)
                        } icon: {
                            Image(systemName: task.done ? "checkmark.circle.fill" : "circle").foregroundStyle(task.done ? .green : .secondary)
                        }
                    }
                }
            }
            if let toast = client.toast { Text(toast).font(.caption2).foregroundStyle(.green) }
        }
        .navigationTitle("Tasks")
    }
}

// MARK: Send

struct SendPage: View {
    @EnvironmentObject private var client: MacClient
    @State private var text = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Send to your Mac").font(.headline)
                TextField("Say or write something", text: $text)
                Button { client.copyToMac(text); text = "" } label: { Label("Copy on Mac", systemImage: "doc.on.clipboard") }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { client.showOnNotch(text); text = "" } label: { Label("Show on notch", systemImage: "rectangle.topthird.inset.filled") }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                if let toast = client.toast { Text(toast).font(.caption2).foregroundStyle(.green) }
            }
        }
    }
}

// MARK: Mac

struct MacPage: View {
    @EnvironmentObject private var client: MacClient
    @State private var volume = 0.5
    @State private var pending: Task<Void, Never>?
    @State private var lastSent = 0.5

    var body: some View {
        VStack(spacing: 8) {
            if let percent = client.status.batteryPercent {
                Gauge(value: Double(percent), in: 0...100) {
                    Image(systemName: client.status.isCharging ? "bolt.fill" : "laptopcomputer")
                } currentValueLabel: {
                    Text("\(percent)%")
                }
                .gaugeStyle(.accessoryCircular)
                .tint(percent <= 20 && !client.status.isCharging ? .red : .green)
            } else {
                Image(systemName: "desktopcomputer").font(.largeTitle).foregroundStyle(.secondary)
                Text("Plugged in").font(.footnote)
            }
            Text(client.status.tasksOpen == 0 ? "No open tasks" : "\(client.status.tasksOpen) open tasks")
                .font(.footnote).foregroundStyle(.secondary)
            if client.status.volume != nil {
                Label("\(Int(volume * 100))%", systemImage: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.footnote)
                Text("Digital Crown: Mac volume").font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                Button { client.screen(lock: true) } label: { Image(systemName: "lock.fill") }
                Button { client.screen(lock: false) } label: { Image(systemName: "moon.fill") }
            }
            if let toast = client.toast { Text(toast).font(.system(size: 10)).foregroundStyle(.orange).multilineTextAlignment(.center) }
        }
        .focusable(client.status.volume != nil)
        .digitalCrownRotation($volume, from: 0, through: 1, by: 0.05, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: volume) { _, level in
            // Wait for the Crown to settle so one turn is one request.
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, abs(level - lastSent) > 0.001 else { return }
                lastSent = level
                client.setVolume(level)
            }
        }
        .onChange(of: client.status.volume) { _, level in
            if let level, pending == nil || pending?.isCancelled == true { volume = level; lastSent = level }
        }
        .onAppear { if let level = client.status.volume { volume = level; lastSent = level } }
    }
}
