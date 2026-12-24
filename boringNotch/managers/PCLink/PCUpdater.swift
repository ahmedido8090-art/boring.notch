//
//  PCUpdater.swift
//  boringNotch
//
//  Sends the PC the newest companion when it connects and is behind (see Shared/PCUpdate.swift). The PC checks the
//  files, installs them with a small launcher of its own, and goes back to the old version if the new one doesn't
//  start; the next connection says which happened.
//

import Defaults
import Foundation

final class PCUpdater: @unchecked Sendable {
    static let shared = PCUpdater()
    private let files = PCUpdate.bundledFiles()
    private lazy var bundledBuild: String? = files.isEmpty ? nil : PCUpdate.build(of: files)
    /// Set when this Mac has sent an update, so the reconnection can say it worked.
    private var sent: String?

    static func install() {
        let updater = PCUpdater.shared
        DispatchQueue.main.async { PCLinkClient.shared.status.bundledBuild = updater.bundledBuild }
        PCLinkClient.shared.onMessage(.updateStatus) { updater.handleStatus($0) }
        PCLinkClient.shared.onConnect { updater.connected(force: false) }
    }

    /// The "Update now" button.
    func updateNow() {
        PCLinkClient.shared.queue.async { [self] in connected(force: true) }
    }

    /// Runs on the link's queue, right after the PC accepted this Mac.
    private func connected(force: Bool) {
        let info = PCLinkClient.shared.peerInfo
        if let last = info["lastUpdate"] as? [String: Any], last["result"] as? String == "rolledBack", let tried = last["build"] as? String {
            Defaults[.pcUpdateFailedBuild] = tried
        }
        let decision = PCUpdate.decide(pcBuild: info["build"] as? String, pcAllows: info["updates"] as? Bool, bundled: bundledBuild,
                                       failedBuild: Defaults[.pcUpdateFailedBuild], automatic: Defaults[.pcLinkAutoUpdate], force: force)
        let wasSent = sent
        sent = nil
        switch decision {
        case .send:
            guard let payload = PCUpdate.message(files: files) else { return }
            sent = bundledBuild
            say("Updating the PC's companion…")
            PCLinkClient.shared.send(.update, payload)
        case .upToDate:
            say(wasSent != nil && wasSent == bundledBuild ? "The PC's companion was updated" : (force ? "The PC's companion is up to date" : nil), clearAfter: 10)
        case .off, .nothingToSend:
            say(nil)
        case .pcTooOld:
            say("The PC's companion is too old to update itself. Copy it over once by hand.")
        case .pcRefuses:
            say("Updates are turned off on the PC")
        case .triedBefore:
            say("The last update didn't start on the PC, so it kept the old version. “Update now” tries again.")
        }
    }

    private func handleStatus(_ payload: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], let state = json["state"] as? String else { return }
        switch state {
        case "installing": say("The PC is installing the update…")
        case "current": say("The PC's companion is up to date", clearAfter: 10)
        case "refused":
            let reason = json["reason"] as? String ?? ""
            say(reason == "off" ? "Updates are turned off on the PC" : "The PC refused the update (\(reason))")
        default: say("The update couldn't be installed on the PC")
        }
    }

    private func say(_ text: String?, clearAfter: Double? = nil) {
        DispatchQueue.main.async {
            let status = PCLinkClient.shared.status
            status.updateText = text
            guard let clearAfter, text != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + clearAfter) { if status.updateText == text { status.updateText = nil } }
        }
    }
}
