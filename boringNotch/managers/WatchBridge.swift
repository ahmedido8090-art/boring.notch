//
//  WatchBridge.swift
//  boringNotch
//
//  Lets the Apple Watch app show what is playing and play/pause/skip. The Mac advertises
//  a small web server on the local network only while "Apple Watch" is on; the Watch has
//  to send the pairing code from Settings with every request, and repeated wrong codes
//  lock pairing for five minutes.
//

import Defaults
import Foundation
import AppKit
import Darwin
import Network

@MainActor
final class WatchBridge: ObservableObject {
    static let shared = WatchBridge()

    @Published private(set) var isRunning = false
    @Published private(set) var lastSeen: Date?
    @Published private(set) var failure: String?

    private var listener: NWListener?
    private var gate = PairingGate(code: "")

    /// What to type on the watch.
    var address: String { "\(Self.localIPv4() ?? ProcessInfo.processInfo.hostName):\(WatchProtocol.port)" }

    /// The Mac's address on the local network. A number works everywhere; a ".local" name doesn't on a watch.
    static func localIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [(name: String, ip: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard interface.ifa_addr?.pointee.sa_family == UInt8(AF_INET), (interface.ifa_flags & UInt32(IFF_UP | IFF_LOOPBACK)) == UInt32(IFF_UP) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            if ip.hasPrefix("169.254.") { continue }
            found.append((String(cString: interface.ifa_name), ip))
        }
        // Wi-Fi (en0) first, then any other.
        return (found.first { $0.name == "en0" } ?? found.first { $0.name.hasPrefix("en") })?.ip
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
            let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: WatchProtocol.port)!)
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
        } catch {
            failure = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: Requests (one per connection)

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        // A client that never finishes its request is dropped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
        read(connection, collected: Data())
    }

    private func read(_ connection: NWConnection, collected: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self else { return }
                var buffer = collected
                if let data { buffer.append(data) }
                switch WatchProtocol.parse(buffer) {
                case .request(let request):
                    self.finish(connection, await self.respond(to: request))
                case .invalid:
                    self.finish(connection, WatchProtocol.response(status: 400))
                case .incomplete:
                    if complete || error != nil { connection.cancel() } else { self.read(connection, collected: buffer) }
                }
            }
        }
    }

    private func finish(_ connection: NWConnection, _ response: Data) {
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Slide keys, locking and volume need "Let the watch control this Mac"; the clipboard needs its own switch.
    private func allowed(_ route: WatchProtocol.Route) -> Bool {
        switch route {
        case .slide, .screen, .setVolume: Defaults[.watchAllowControl]
        case .clips: Defaults[.watchShareClipboard]
        default: true
        }
    }

    /// 204 when the helper did it, 503 when it couldn't (usually Accessibility isn't allowed for it).
    private func helperResponse(_ action: WatchKeyAction) async -> Data {
        let done = await XPCHelperClient.shared.performWatchAction(action)
        return WatchProtocol.response(status: done ? 204 : 503)
    }

    private func respond(to request: WatchProtocol.Request) async -> Data {
        let route = WatchProtocol.route(request)
        guard route != .unknown else { return WatchProtocol.response(status: 404) }
        switch gate.check(request.code ?? "") {
        case .wrong: return WatchProtocol.response(status: 401)
        case .lockedOut: return WatchProtocol.response(status: 429)
        case .accepted: break
        }
        guard allowed(route) else { return WatchProtocol.response(status: 403) }
        lastSeen = Date()
        switch route {
        case .state:
            let body = (try? JSONEncoder().encode(currentState())) ?? Data()
            return WatchProtocol.response(status: 200, body: body)
        case .status:
            return json(status())
        case .tasks:
            let tasks = TaskManager.shared.todayTasks.map { WatchProtocol.WatchTask(id: $0.id.uuidString, title: $0.title, done: $0.done) }
            return json(tasks)
        case .command(let command):
            switch command {
            case .togglePlay: MusicManager.shared.togglePlay()
            case .next: MusicManager.shared.nextTrack()
            case .previous: MusicManager.shared.previousTrack()
            }
            return WatchProtocol.response(status: 204)
        case .toggleTask(let id):
            guard let uuid = UUID(uuidString: id), TaskManager.shared.tasks.contains(where: { $0.id == uuid }) else { return WatchProtocol.response(status: 404) }
            TaskManager.shared.toggle(uuid)
            return WatchProtocol.response(status: 204)
        case .addTask(let title):
            TaskManager.shared.add(title)
            return WatchProtocol.response(status: 204)
        case .copyText(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return WatchProtocol.response(status: 204)
        case .showMessage(let text):
            let banner = CustomBanner(kind: .message, title: String(localized: "From your Apple Watch"), subtitle: text, symbol: "applewatch")
            NotchBannerCenter.shared.submit(NotchBanner(id: "watch-message", content: .custom(banner), priority: .normal, duration: 8, requeueIfPreempted: false))
            return WatchProtocol.response(status: 204)
        case .setVolume(let level):
            VolumeManager.shared.setAbsolute(Float32(level))
            return WatchProtocol.response(status: 204)
        case .clips:
            return json(clips())
        case .slide(let next):
            return await helperResponse(next ? .slideNext : .slidePrevious)
        case .screen(let lock):
            return await helperResponse(lock ? .lockScreen : .sleepDisplay)
        case .unknown:
            return WatchProtocol.response(status: 404)
        }
    }

    private func json<T: Encodable>(_ value: T) -> Data {
        WatchProtocol.response(status: 200, body: (try? JSONEncoder().encode(value)) ?? Data())
    }

    private func status() -> WatchProtocol.MacStatus {
        let battery = BatteryStatusViewModel.shared
        let hasBattery = battery.levelBattery > 0
        return .init(batteryPercent: hasBattery ? Int(battery.levelBattery.rounded()) : nil, isCharging: battery.isCharging,
                     volume: VolumeManager.shared.hasVolumeControl && Defaults[.watchAllowControl] ? Double(VolumeManager.shared.rawVolume) : nil,
                     tasksOpen: TaskManager.shared.openToday.count)
    }

    private func currentState() -> WatchProtocol.NowPlaying {
        let music = MusicManager.shared
        let lyric = music.isPlaying ? GapLyric.current(at: Date(), musicManager: music, lyrics: LyricsService.shared)?.text : nil
        var color: [Double]?
        if !music.songTitle.isEmpty, let c = (music.vibrantColor ?? music.avgColor).usingColorSpace(.sRGB) {
            color = [Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)]
        }
        return .init(title: music.songTitle, artist: music.artistName, isPlaying: music.isPlaying,
                     elapsed: music.estimatedPlaybackPosition(), duration: music.songDuration, lyric: lyric, color: color)
    }

    /// The latest few copied texts. Images and files are left out, and so is anything long.
    private func clips() -> [WatchProtocol.WatchClip] {
        ClipboardHistory.shared.entries.compactMap { entry -> WatchProtocol.WatchClip? in
            guard let text = entry.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return .init(id: entry.id.uuidString, text: String(text.prefix(WatchProtocol.maxClipLength)))
        }
        .prefix(WatchProtocol.maxClips).map { $0 }
    }
}

extension Defaults.Keys {
    static let watchPairingCode = Key<String>("watchPairingCode", default: "")
    /// Let the watch press slide keys, change the volume, and lock or sleep the screen.
    static let watchAllowControl = Key<Bool>("watchAllowControl", default: true)
    /// Let the watch read the last few copied texts. Off until asked for: the link is not encrypted.
    static let watchShareClipboard = Key<Bool>("watchShareClipboard", default: false)
}
