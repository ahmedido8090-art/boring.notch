//
//  WatchBridge.swift
//  boringNotch
//
//  Lets the Apple Watch app show what is playing and play/pause/skip. The Mac advertises
//  a service on the local network only while "Apple Watch" is on; the Watch has to send
//  the pairing code from Settings before it is told or allowed anything, and repeated
//  wrong codes lock pairing for five minutes.
//

import Combine
import Defaults
import Foundation
import Network

@MainActor
final class WatchBridge: ObservableObject {
    static let shared = WatchBridge()

    @Published private(set) var connectedWatches = 0
    @Published private(set) var isRunning = false
    @Published private(set) var failure: String?

    private var listener: NWListener?
    private var sessions: [ObjectIdentifier: Session] = [:]
    private var gate = PairingGate(code: "")
    private var observers = Set<AnyCancellable>()

    private final class Session {
        let connection: NWConnection
        var buffer = WatchProtocol.LineBuffer()
        var authorized = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    /// Starts or stops to match the switch and the saved code.
    func refresh() {
        guard FeatureFlag.watchBridge.isEnabled else { return stop() }
        if Defaults[.watchPairingCode].isEmpty { Defaults[.watchPairingCode] = PairingGate.makeCode() }
        if isRunning, gate.code == Defaults[.watchPairingCode] { return }
        stop()
        start()
    }

    func newCode() {
        Defaults[.watchPairingCode] = PairingGate.makeCode()
        refresh()
    }

    private func start() {
        gate = PairingGate(code: Defaults[.watchPairingCode])
        do {
            let parameters = NWParameters.tcp
            let listener = try NWListener(using: parameters)
            listener.service = NWListener.Service(name: Host.current().localizedName ?? "Mac", type: WatchProtocol.serviceType)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready: self?.isRunning = true; self?.failure = nil
                    case .failed(let error): self?.failure = error.localizedDescription; self?.stop()
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
            observe()
        } catch {
            failure = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for session in sessions.values { session.connection.cancel() }
        sessions.removeAll()
        observers.removeAll()
        isRunning = false
        connectedWatches = 0
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        // Nobody else should ever be on this: cap it.
        guard sessions.count < 4 else { connection.cancel(); return }
        let session = Session(connection)
        let id = ObjectIdentifier(session)
        sessions[id] = session
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed, .cancelled: self?.drop(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive(session, id: id)
    }

    private func drop(_ id: ObjectIdentifier) {
        sessions[id]?.connection.cancel()
        sessions[id] = nil
        connectedWatches = sessions.values.filter(\.authorized).count
    }

    private func receive(_ session: Session, id: ObjectIdentifier) {
        session.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.sessions[id] != nil else { return }
                if let data, !data.isEmpty {
                    guard let lines = session.buffer.append(data) else { return self.drop(id) }
                    for line in lines { self.handle(WatchProtocol.decode(line), from: session, id: id) }
                }
                if complete || error != nil { return self.drop(id) }
                self.receive(session, id: id)
            }
        }
    }

    private func handle(_ message: WatchProtocol.Message?, from session: Session, id: ObjectIdentifier) {
        guard let message else { return }
        switch message {
        case .hello(let code):
            switch gate.check(code) {
            case .accepted:
                session.authorized = true
                connectedWatches = sessions.values.filter(\.authorized).count
                send(.accepted, to: session)
                send(.state(currentState()), to: session)
            case .wrong:
                send(.rejected(reason: "Wrong code"), to: session)
            case .lockedOut:
                send(.rejected(reason: "Too many tries. Pairing is locked for a few minutes."), to: session)
                drop(id)
            }
        case .command(let command):
            guard session.authorized else { return }
            switch command {
            case .togglePlay: MusicManager.shared.togglePlay()
            case .next: MusicManager.shared.nextTrack()
            case .previous: MusicManager.shared.previousTrack()
            }
        case .accepted, .rejected, .state:
            break
        }
    }

    // MARK: State

    private func observe() {
        let music = MusicManager.shared
        Publishers.CombineLatest3(music.$songTitle, music.$artistName, music.$isPlaying)
            .dropFirst()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.broadcast() }
            .store(in: &observers)
    }

    private func currentState() -> WatchProtocol.NowPlaying {
        let music = MusicManager.shared
        return .init(title: music.songTitle, artist: music.artistName, isPlaying: music.isPlaying,
                     elapsed: music.estimatedPlaybackPosition(), duration: music.songDuration)
    }

    private func broadcast() {
        let state = WatchProtocol.Message.state(currentState())
        for session in sessions.values where session.authorized { send(state, to: session) }
    }

    private func send(_ message: WatchProtocol.Message, to session: Session) {
        guard let data = WatchProtocol.encode(message) else { return }
        session.connection.send(content: data, completion: .contentProcessed { _ in })
    }
}

extension Defaults.Keys {
    static let watchPairingCode = Key<String>("watchPairingCode", default: "")
}
