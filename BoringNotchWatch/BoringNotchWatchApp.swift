//
//  BoringNotchWatchApp.swift
//  BoringNotchWatch
//
//  Now Playing and play/pause/skip for the Mac running Boring Notch.
//  Enter the pairing code from the Mac's Settings → Extras → Apple Watch once.
//

import SwiftUI

@main
struct BoringNotchWatchApp: App {
    @StateObject private var client = MacClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .onAppear { client.start() }
        }
    }
}
