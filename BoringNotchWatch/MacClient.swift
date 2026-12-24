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
    /// When `nowPlaying` last arrived, so the progress can keep ticking between updates.
    @Published private(set) var nowPlayingAt = Date()
    @Published private(set) var tasks: [WatchProtocol.WatchTask] = []
    @Published private(set) var status = WatchProtocol.MacStatus.unknown
    @Published private(set) var clips: [WatchProtocol.WatchClip] = []
    /// Set when the Mac says the clipboard isn't shared (or the controls are off), so the page can explain.
    @Published private(set) var clipboardOff = false
    /// A short note after sending something ("Copied", "Sent"), cleared after a moment.
    @Published private(set) var toast: String?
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
            var tick = 0
            while !Task.isCancelled {
                await self?.refresh()
                // Tasks and the Mac's status change slowly: every other round is plenty.
                if tick % 2 == 0, self?.phase == .connected { await self?.refreshDetails() }
                tick += 1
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

    // MARK: Tasks, clipboard, messages, volume

    func toggle(_ task: WatchProtocol.WatchTask) {
        // Flip it here first so the checkmark answers the tap at once.
        if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i].done.toggle() }
        Task {
            _ = await request("/tasks/toggle", method: "POST", query: ["id": task.id])
            await refreshDetails()
        }
    }

    func addTask(_ title: String) {
        Task {
            let ok = await request("/tasks/add", method: "POST", query: ["title": title]) != nil
            say(ok ? String(localized: "Task added") : String(localized: "Couldn't reach the Mac"))
            await refreshDetails()
        }
    }

    func copyToMac(_ text: String) {
        Task {
            let ok = (await request("/clipboard", method: "POST", query: ["text": text]))?.1 == 204
            say(ok ? String(localized: "Copied on your Mac") : String(localized: "Couldn't send"))
        }
    }

    func showOnNotch(_ text: String) {
        Task {
            let ok = (await request("/message", method: "POST", query: ["text": text]))?.1 == 204
            say(ok ? String(localized: "Shown on the notch") : String(localized: "Couldn't send"))
        }
    }

    func refreshClips() async {
        guard let (data, code) = await request("/clipboard", method: "GET") else { return }
        clipboardOff = code == 403
        if code == 200, let list = try? JSONDecoder().decode([WatchProtocol.WatchClip].self, from: data) { clips = list }
    }

    func slide(next: Bool) {
        Task {
            let code = (await request(next ? "/clicker/next" : "/clicker/previous", method: "POST"))?.1
            if code != 204 { say(Self.reason(for: code)) }
        }
    }

    func screen(lock: Bool) {
        Task {
            let code = (await request(lock ? "/screen/lock" : "/screen/sleep", method: "POST"))?.1
            say(code == 204 ? (lock ? String(localized: "Locked") : String(localized: "Screen asleep")) : Self.reason(for: code))
        }
    }

    private static func reason(for code: Int?) -> String {
        switch code {
        case 403: String(localized: "Turned off on the Mac (Settings → Extras)")
        case 503: String(localized: "Allow Accessibility for Boring Notch's helper")
        case nil: String(localized: "Couldn't reach the Mac")
        default: String(localized: "Didn't work")
        }
    }

    func setVolume(_ level: Double) {
        Task { _ = await request("/volume", method: "POST", query: ["level": String(format: "%.2f", level)]) }
    }

    private func say(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toast == text { toast = nil }
        }
    }

    private func refreshDetails() async {
        if let (data, code) = await request("/tasks", method: "GET"), code == 200,
           let list = try? JSONDecoder().decode([WatchProtocol.WatchTask].self, from: data) { tasks = list }
        if let (data, code) = await request("/status", method: "GET"), code == 200,
           let value = try? JSONDecoder().decode(WatchProtocol.MacStatus.self, from: data) { status = value }
    }

    private func refresh() async {
        guard let (data, status) = await request("/state", method: "GET") else {
            phase = .offline(String(localized: "Can't reach your Mac. Same Wi-Fi? Is Apple Watch on in Boring Notch?"))
            return
        }
        switch status {
        case 200:
            if let state = try? JSONDecoder().decode(WatchProtocol.NowPlaying.self, from: data) {
                nowPlaying = state
                nowPlayingAt = Date()
            }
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

    /// Query values are percent-encoded by hand: URLComponents leaves "&" and "+" alone, which would split or garble the text.
    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }

    private func request(_ path: String, method: String, query: [String: String] = [:]) async -> (Data, Int)? {
        let host = address.contains(":") ? address : "\(address):\(WatchProtocol.port)"
        let queryText = query.isEmpty ? "" : "?" + query.map { "\($0.key)=\(Self.encode($0.value))" }.sorted().joined(separator: "&")
        guard let url = URL(string: "http://\(host)\(path)\(queryText)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(code, forHTTPHeaderField: WatchProtocol.codeHeader)
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return nil }
        return (data, http.statusCode)
    }
}
