//
//  MacClient.swift
//  BoringNotchWatch
//
//  Finds the Mac on the local network, sends the pairing code, then relays now-playing
//  and commands. Reconnects by itself when the Mac goes away.
//

import Foundation
import Network
import SwiftUI

@MainActor
final class MacClient: ObservableObject {
    enum Phase: Equatable {
        case searching
        case needsCode(String?)
        case connected
    }

    @Published private(set) var phase: Phase = .searching
    @Published private(set) var nowPlaying = WatchProtocol.NowPlaying.idle
    @AppStorage("pairingCode") var code = ""

    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var buffer = WatchProtocol.LineBuffer()
    private var retry: Task<Void, Never>?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: WatchProtocol.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, self.connection == nil, let first = results.first else { return }
                self.connect(to: first.endpoint)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    /// Use a newly typed code.
    func submit(_ newCode: String) {
        code = newCode.filter(\.isNumber)
        guard let connection else { return restart() }
        send(.hello(code: code), on: connection)
    }

    func send(_ command: WatchProtocol.Command) {
        guard phase == .connected, let connection else { return }
        send(.command(command), on: connection)
    }

    private func connect(to endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection
        buffer = WatchProtocol.LineBuffer()
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                switch state {
                case .ready:
                    if self.code.isEmpty { self.phase = .needsCode(nil) } else { self.send(.hello(code: self.code), on: connection) }
                    self.receive(on: connection)
                case .failed, .cancelled:
                    self.lost()
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                if let data, let lines = self.buffer.append(data) {
                    for line in lines { self.handle(WatchProtocol.decode(line)) }
                } else if data != nil {
                    return self.lost()
                }
                if complete || error != nil { return self.lost() }
                self.receive(on: connection)
            }
        }
    }

    private func handle(_ message: WatchProtocol.Message?) {
        switch message {
        case .accepted?: phase = .connected
        case .rejected(let reason)?: phase = .needsCode(reason)
        case .state(let state)?: nowPlaying = state
        default: break
        }
    }

    private func send(_ message: WatchProtocol.Message, on connection: NWConnection) {
        guard let data = WatchProtocol.encode(message) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func lost() {
        connection?.cancel()
        connection = nil
        if phase == .connected { phase = .searching }
        nowPlaying = .idle
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.restart()
        }
    }

    private func restart() {
        connection?.cancel()
        connection = nil
        browser?.cancel()
        browser = nil
        if case .needsCode = phase {} else { phase = .searching }
        start()
    }
}
