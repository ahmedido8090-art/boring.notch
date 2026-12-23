//
//  MacClient.swift
//  BoringNotchWatch
//
//  Talks to the Mac over plain HTTP with URLSession (the only networking a watch allows
//  without an audio session). The Mac's address and the pairing code are typed once.
//

import Foundation
import SwiftUI

@MainActor
final class MacClient: ObservableObject {
    enum Phase: Equatable {
        case needsSetup(String?)
        case connected
        case offline(String)
    }

    @Published private(set) var phase: Phase = .needsSetup(nil)
    @Published private(set) var nowPlaying = WatchProtocol.NowPlaying.idle
    @AppStorage("macAddress") var address = ""
    @AppStorage("pairingCode") var code = ""

    private var polling: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    func start() {
        guard polling == nil, !address.isEmpty, !code.isEmpty else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func connect(address newAddress: String, code newCode: String) {
        polling?.cancel()
        polling = nil
        address = newAddress.trimmingCharacters(in: .whitespaces)
        code = newCode.filter(\.isNumber)
        phase = .needsSetup(nil)
        start()
    }

    func forget() {
        polling?.cancel()
        polling = nil
        code = ""
        nowPlaying = .idle
        phase = .needsSetup(nil)
    }

    func send(_ command: WatchProtocol.Command) {
        Task {
            _ = await request("/command/\(command.rawValue)", method: "POST")
            await refresh()
        }
    }

    private func refresh() async {
        guard let (data, status) = await request("/state", method: "GET") else {
            phase = .offline(String(localized: "Can't reach your Mac. Same Wi-Fi? Is Apple Watch on in Boring Notch?"))
            return
        }
        switch status {
        case 200:
            if let state = try? JSONDecoder().decode(WatchProtocol.NowPlaying.self, from: data) { nowPlaying = state }
            phase = .connected
        case 401: stopWith(String(localized: "Wrong code"))
        case 429: stopWith(String(localized: "Too many tries. Wait a few minutes."))
        default: phase = .offline(String(localized: "Unexpected answer from the Mac"))
        }
    }

    private func stopWith(_ message: String) {
        polling?.cancel()
        polling = nil
        phase = .needsSetup(message)
    }

    private func request(_ path: String, method: String) async -> (Data, Int)? {
        let host = address.contains(":") ? address : "\(address):\(WatchProtocol.port)"
        guard let url = URL(string: "http://\(host)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(code, forHTTPHeaderField: WatchProtocol.codeHeader)
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return nil }
        return (data, http.statusCode)
    }
}
