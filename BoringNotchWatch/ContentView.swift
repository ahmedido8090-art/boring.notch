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
                TasksPage()
                SendPage()
                MacPage()
            }
            .tabViewStyle(.verticalPage)
        }
    }
}

struct NowPlayingView: View {
    @EnvironmentObject private var client: MacClient

    var body: some View {
        let state = client.nowPlaying
        VStack(spacing: 6) {
            if state.title.isEmpty {
                Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
                Text("Nothing playing").font(.footnote)
            } else {
                Text(state.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                Text(state.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if state.duration > 0 {
                    ProgressView(value: min(state.elapsed, state.duration), total: state.duration).tint(.pink)
                }
            }
            HStack(spacing: 14) {
                control("backward.fill", .previous)
                control(state.isPlaying ? "pause.fill" : "play.fill", .togglePlay, large: true)
                control("forward.fill", .next)
            }
        }
        .padding(.horizontal, 4)
    }

    private func control(_ symbol: String, _ command: WatchProtocol.Command, large: Bool = false) -> some View {
        Button { client.send(command) } label: {
            Image(systemName: symbol).font(large ? .title2 : .body)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.rawValue)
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
                Text("Turn the Digital Crown for volume").font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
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
