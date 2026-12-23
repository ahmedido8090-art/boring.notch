//
//  ContentView.swift
//  BoringNotchWatch
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var client: MacClient
    @State private var typed = ""

    var body: some View {
        switch client.phase {
        case .searching:
            VStack(spacing: 8) {
                ProgressView()
                Text("Looking for your Mac…").font(.footnote).multilineTextAlignment(.center)
                Text("Turn on Apple Watch in Boring Notch → Extras.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        case .needsCode(let problem):
            ScrollView {
                VStack(spacing: 8) {
                    Text("Pairing code").font(.headline)
                    Text("Shown on your Mac in Settings → Extras → Apple Watch.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    TextField("6 digits", text: $typed)
                        .multilineTextAlignment(.center)
                    if let problem { Text(problem).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    Button("Pair") { client.submit(typed) }
                        .disabled(typed.filter(\.isNumber).count != 6)
                }
            }
        case .connected:
            NowPlayingView()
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
