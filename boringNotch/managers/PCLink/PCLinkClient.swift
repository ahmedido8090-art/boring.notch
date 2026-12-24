//
//  PCLinkClient.swift
//  boringNotch
//
//  The Mac's side of the link to the Windows companion: one TLS connection, kept alive and reconnected
//  by itself. The companion's certificate is pinned when you pair (with a code shown on the PC), and
//  afterwards a token proves this Mac. Everything else (screen, control, clipboard...) rides on it.
//

import CryptoKit
import Defaults
import Foundation
import Network
import Security

/// What the settings page shows.
@MainActor
final class PCLinkStatus: ObservableObject {
    enum State: Equatable {
        case off, notPaired, paused, connecting, connected
        case failed(String)
    }

    @Published var state: State = .off
    @Published var pcName = ""
    @Published var roundTripMs: Double?
    @Published var pairingMessage: String?
    /// File transfers: what is happening, how far along (0...1), and the last file that arrived here.
    @Published var transferText: String?
    @Published var transferFraction: Double?
    @Published var lastReceived: URL?
    /// Updating the companion: the build the PC runs, the build this Mac carries, and a line about how it is going.
    @Published var pcBuild: String?
    @Published var bundledBuild: String?
    @Published var updateText: String?
}

/// The pinned certificate and the token, kept in the Keychain.
struct PCLinkCredentials: Codable, Equatable {
    var host: String
    var fingerprint: String
    var token: String

    private static let service = "boringNotch.pclink"

    static func load() -> PCLinkCredentials? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(PCLinkCredentials.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.remove()
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
                                   kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func remove() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

enum PCLinkError: Error, Equatable {
    case unreachable, wrongCode, closed, locked, impostor, other(String)

    var text: String {
        switch self {
        case .unreachable: String(localized: "Couldn't reach the PC. Check the address and that the companion is running.")
        case .wrongCode: String(localized: "That code is wrong.")
        case .closed: String(localized: "Pairing isn't open on the PC. Choose “Pair a new Mac” in the companion's tray menu first.")
        case .locked: String(localized: "Too many wrong codes. Wait five minutes, or restart the companion.")
        case .impostor: String(localized: "The PC didn't prove it knows the code. Nothing was saved.")
        case .other(let message): message
        }
    }
}

final class PCLinkClient: @unchecked Sendable {
    static let shared = PCLinkClient()
    let status = PCLinkStatus()

    /// All connection state lives on this queue.
    let queue = DispatchQueue(label: "boringNotch.pclink")
    private var connection: NWConnection?
    private var decoder = PCLink.Decoder()
    private var handlers: [PCLink.Kind: (Data) -> Void] = [:]
    private var connectedObservers: [() -> Void] = []
    /// What the PC said about itself when it accepted this Mac (its build, whether it takes updates, how its last update went). Read on `queue`.
    private(set) var peerInfo: [String: Any] = [:]
    private var disconnectedObservers: [() -> Void] = []
    private var pingTimer: DispatchSourceTimer?
    private var retryWork: DispatchWorkItem?
    private var generation = 0
    private var authenticated = false
    private var retryDelay = 2.0
    private var pairing: (code: String, done: (Result<Void, PCLinkError>) -> Void)?
    private var seenFingerprint = ""
    private var bestRoundTrip = Double.infinity
    /// The PC's clock minus this Mac's, in seconds, once measured.
    private(set) var clockOffset: Double?

    var isConnected: Bool { queue.sync { authenticated } }

    // MARK: - Public

    /// Starts or stops to match the settings. Safe to call whenever they change.
    func refresh() {
        queue.async { [self] in
            let enabled = Defaults[.pcLinkEnabled] && !Defaults[.pcLinkHost].isEmpty
            let creds = PCLinkCredentials.load()
            if !enabled {
                tearDown()
                setState(.off)
            } else if Defaults[.pcLinkPaused] {
                tearDown()
                setState(.paused)
            } else if creds == nil {
                tearDown()
                setState(.notPaired)
            } else if connection == nil, pairing == nil {
                connect()
            }
        }
    }

    func onMessage(_ kind: PCLink.Kind, _ handler: @escaping (Data) -> Void) {
        queue.async { self.handlers[kind] = handler }
    }

    func onConnect(_ block: @escaping () -> Void) { queue.async { self.connectedObservers.append(block) } }
    func onDisconnect(_ block: @escaping () -> Void) { queue.async { self.disconnectedObservers.append(block) } }

    func send(_ kind: PCLink.Kind, _ payload: Data = Data()) {
        queue.async { [self] in
            guard authenticated, let connection else { return }
            connection.send(content: PCLink.encode(.init(kind: kind, payload: payload)), completion: .contentProcessed { _ in })
        }
    }

    /// Like `send`, but says when the bytes have been handed to the network (so a large transfer can pace itself).
    func send(_ kind: PCLink.Kind, _ payload: Data, completion: @escaping (Bool) -> Void) {
        queue.async { [self] in
            guard authenticated, let connection else { return completion(false) }
            connection.send(content: PCLink.encode(.init(kind: kind, payload: payload)), completion: .contentProcessed { completion($0 == nil) })
        }
    }

    func sendJSON<T: Encodable>(_ kind: PCLink.Kind, _ value: T) {
        if let data = try? JSONEncoder().encode(value) { send(kind, data) }
    }

    /// Pairs with the companion using the code it is showing. On success the certificate and token are kept.
    func pair(host: String, code: String, completion: @escaping (Result<Void, PCLinkError>) -> Void) {
        queue.async { [self] in
            tearDown()
            pairing = (code, completion)
            connect(host: host, pinned: nil)
        }
    }

    /// Asks the PC to start or stop sending its screen.
    func watchPC(_ on: Bool) {
        guard Thread.isMainThread else { return DispatchQueue.main.async { self.watchPC(on) } }
        MainActor.assumeIsolated { sendWatchPC(on) }
    }

    @MainActor private func sendWatchPC(_ on: Bool) {
        sendJSON(.status, ["cmd": PCLinkValue.string("watchPC"), "on": PCLinkValue.bool(on), "audio": PCLinkValue.bool(Defaults[.pcLinkSound]),
                           "quality": PCLinkValue.string(PCAutoQualityController.shared.effective.rawValue)])
        PCAudioPlayer.shared.setOpen(on && Defaults[.pcLinkSound])
    }

    func forgetPC() {
        PCLinkCredentials.remove()
        queue.async { [self] in
            tearDown()
            setState(.notPaired)
        }
    }

    // MARK: - Connection

    private func setState(_ state: PCLinkStatus.State) {
        DispatchQueue.main.async { self.status.state = state }
    }

    private func tearDown() {
        generation += 1
        retryWork?.cancel()
        pingTimer?.cancel()
        pingTimer = nil
        let wasConnected = authenticated
        authenticated = false
        bestRoundTrip = .infinity
        clockOffset = nil
        connection?.cancel()
        connection = nil
        decoder = PCLink.Decoder()
        if wasConnected { disconnectedObservers.forEach { $0() } }
        DispatchQueue.main.async { self.status.roundTripMs = nil }
    }

    private func connect() {
        guard let creds = PCLinkCredentials.load() else { return }
        setState(.connecting)
        connect(host: creds.host, pinned: creds.fingerprint)
    }

    private func connect(host: String, pinned: String?) {
        generation += 1
        let mine = generation
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { [weak self] _, trust, complete in
            let ref = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(ref) as? [SecCertificate], let leaf = chain.first else { return complete(false) }
            let fingerprint = PCLink.fingerprint(ofCertificateDER: SecCertificateCopyData(leaf) as Data)
            self?.seenFingerprint = fingerprint
            // Normal connections only accept the certificate that was pinned at pairing. While pairing there is
            // nothing pinned yet, and the code proof (which covers this fingerprint) is what makes it safe.
            complete(pinned == nil || PCLink.matches(fingerprint, pinned ?? ""))
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: tls, tcp: tcp)
        // Real-time class: on Wi-Fi this puts the traffic in the video queue, which waits less for other devices.
        parameters.serviceClass = .interactiveVideo
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: PCLink.port)!, using: parameters)
        connection = conn
        decoder = PCLink.Decoder()
        authenticated = false
        conn.stateUpdateHandler = { [weak self] state in
            guard let self, self.generation == mine else { return }
            switch state {
            case .ready:
                self.sendNow(.hello, json: ["v": 1, "name": Host.current().localizedName ?? "Mac"])
                self.receive(mine)
            case .failed, .waiting:
                self.connectionLost(mine, unreachable: true)
            case .cancelled:
                break
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func sendNow(_ kind: PCLink.Kind, json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        connection?.send(content: PCLink.encode(.init(kind: kind, payload: data)), completion: .contentProcessed { _ in })
    }

    private func receive(_ mine: Int) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, self.generation == mine else { return }
            if let data, !data.isEmpty {
                for message in self.decoder.feed(data) { self.handle(message) }
                if self.decoder.failed { return self.connectionLost(mine, unreachable: false) }
            }
            if isComplete || error != nil { return self.connectionLost(mine, unreachable: false) }
            self.receive(mine)
        }
    }

    private func connectionLost(_ mine: Int, unreachable: Bool) {
        guard generation == mine else { return }
        let wasPairing = pairing
        tearDown()
        if let wasPairing {
            pairing = nil
            wasPairing.done(.failure(.unreachable))
            return
        }
        guard Defaults[.pcLinkEnabled], !Defaults[.pcLinkPaused], PCLinkCredentials.load() != nil else { return }
        setState(unreachable ? .failed(String(localized: "Waiting for the PC")) : .connecting)
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        retryWork = work
        queue.asyncAfter(deadline: .now() + retryDelay, execute: work)
        retryDelay = min(10, retryDelay * 1.6)
    }

    // MARK: - Messages

    private func handle(_ message: PCLink.Message) {
        let json = (try? JSONSerialization.jsonObject(with: message.payload)) as? [String: Any]
        switch message.kind {
        case .hello:
            if let pairing {
                let proof = PCLink.pairingProof(code: pairing.code, role: .mac, certificateFingerprint: seenFingerprint)
                sendNow(.pairProof, json: ["proof": proof])
            } else if let creds = PCLinkCredentials.load() {
                sendNow(.auth, json: ["token": creds.token])
            }
        case .pairResult:
            guard let pairing else { return }
            self.pairing = nil
            if json?["ok"] as? Bool == true, let token = json?["token"] as? String, let theirProof = json?["proof"] as? String {
                let expected = PCLink.pairingProof(code: pairing.code, role: .pc, certificateFingerprint: seenFingerprint)
                guard PCLink.matches(theirProof, expected) else {
                    tearDown()
                    return pairing.done(.failure(.impostor))
                }
                PCLinkCredentials(host: Defaults[.pcLinkHost], fingerprint: seenFingerprint, token: token).save()
                tearDown()
                refresh()
                pairing.done(.success(()))
            } else {
                let reason = json?["reason"] as? String
                tearDown()
                pairing.done(.failure(reason == "locked" ? .locked : (reason == "closed" ? .closed : .wrongCode)))
            }
        case .authResult:
            if json?["ok"] as? Bool == true {
                authenticated = true
                retryDelay = 2
                let name = json?["name"] as? String ?? "PC"
                peerInfo = json ?? [:]
                let build = json?["build"] as? String
                DispatchQueue.main.async { self.status.pcName = name; self.status.pcBuild = build }
                setState(.connected)
                startPinging()
                connectedObservers.forEach { $0() }
            } else {
                let reason = json?["reason"] as? String
                tearDown()
                setState(reason == "paused" ? .failed(String(localized: "Sharing is paused on the PC")) : .failed(String(localized: "The PC doesn't know this Mac. Pair again.")))
                if reason != "paused" { PCLinkCredentials.remove() }
            }
        case .pong:
            if message.payload.count >= 8 {
                let sent = message.payload.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
                let rtt = (Double(DispatchTime.now().uptimeNanoseconds) - Double(sent)) / 1e6
                DispatchQueue.main.async { self.status.roundTripMs = rtt }
                // The PC adds its clock to the reply: assuming the reply took half the round trip, the difference
                // between the two clocks is known. The smallest round trip gives the most trustworthy value.
                if message.payload.count >= 16 {
                    let bits = message.payload.dropFirst(8).prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                    let pcTime = Double(bitPattern: bits)
                    if rtt <= bestRoundTrip + 0.5 {
                        bestRoundTrip = min(bestRoundTrip, rtt)
                        clockOffset = pcTime - (Date().timeIntervalSince1970 - rtt / 2000)
                    }
                }
            }
        default:
            handlers[message.kind]?(message.payload)
        }
    }

    private func startPinging() {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 2)
        timer.setEventHandler { [weak self] in
            var stamp = DispatchTime.now().uptimeNanoseconds
            self?.send(.ping, Data(bytes: &stamp, count: 8))
        }
        timer.resume()
        pingTimer = timer
    }
}

extension Defaults.Keys {
    static let pcLinkEnabled = Key<Bool>("pcLinkEnabled", default: false)
    static let pcLinkHost = Key<String>("pcLinkHost", default: "")
    /// Everything stops (and the PC is told) while this is on.
    static let pcLinkPaused = Key<Bool>("pcLinkPaused", default: false)
}

/// A JSON value for the small control messages.
enum PCLinkValue: Codable, Equatable {
    case string(String), bool(Bool), number(Double)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) } else if let n = try? c.decode(Double.self) { self = .number(n) } else { self = .string(try c.decode(String.self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .string(let s): try c.encode(s); case .bool(let b): try c.encode(b); case .number(let n): try c.encode(n) }
    }
}
extension PCLinkValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension Defaults.Keys {
    /// Sound follows the screen being watched, both ways.
    static let pcLinkSound = Key<Bool>("pcLinkSound", default: true)
    /// How much sound the Mac holds back before playing the PC's, in milliseconds.
    static let pcLinkSoundCushionMs = Key<Double>("pcLinkSoundCushionMs", default: 110)
}

extension Defaults.Keys {
    /// How the PC's screen is encoded when watched here.
    static let pcLinkQuality = Key<PCQuality>("pcLinkQuality", default: .balanced)
    /// Whether the PC may put files in Downloads.
    static let pcLinkAllowFiles = Key<Bool>("pcLinkAllowFiles", default: true)
    /// Send the PC the newest companion when it connects and is behind.
    static let pcLinkAutoUpdate = Key<Bool>("pcLinkAutoUpdate", default: true)
    /// The build the PC tried and went back from; not sent again unless asked for.
    static let pcUpdateFailedBuild = Key<String>("pcUpdateFailedBuild", default: "")
}

extension PCQuality: Defaults.Serializable {}
