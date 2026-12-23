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
