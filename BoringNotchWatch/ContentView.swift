//
//  ContentView.swift
//  BoringNotchWatch
//

import SwiftUI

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
        VStack(spacing: 5) {
            if state.title.isEmpty {
                Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
                Text("Nothing playing").font(.footnote)
            } else {
                Text(state.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                Text(state.artist).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                if let lyric = state.lyric {
                    Text(lyric)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(tint)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .id(lyric)
                        .transition(.opacity)
                }
                if state.duration > 0 {
                    ProgressView(value: min(state.elapsed, state.duration), total: state.duration).tint(tint)
                }
            }
            HStack(spacing: 14) {
                control("backward.fill", .previous, tint: tint)
                control(state.isPlaying ? "pause.fill" : "play.fill", .togglePlay, tint: tint, large: true)
                control("forward.fill", .next, tint: tint)
            }
        }
        .padding(.horizontal, 4)
        .animation(.easeInOut(duration: 0.3), value: state.lyric)
        // The page takes the cover's colour: a wash from the top fading to black.
        .containerBackground(for: .tabView) {
            LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.18), .black], startPoint: .top, endPoint: .bottom)
        }
    }

    private func control(_ symbol: String, _ command: WatchProtocol.Command, tint: Color, large: Bool = false) -> some View {
        Button { client.send(command) } label: {
            Image(systemName: symbol).font(large ? .title2 : .body).foregroundStyle(large ? tint : .white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.rawValue)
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
