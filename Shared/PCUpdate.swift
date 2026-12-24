//
//  PCUpdate.swift
//  Shared
//
//  Keeping the Windows companion up to date from the Mac. The Mac app carries the companion's files; when the PC's
//  copy differs it sends them over the paired, encrypted link and the PC installs them (and goes back to the old
//  version by itself if the new one doesn't start). The pure rules live here so they can be tested; the companion
//  (companion/windows/bn_update.py) implements the same ones.
//

import CryptoKit
import Foundation

enum PCUpdate {
    /// The launcher that carries out an update. It is installed by hand once and never replaced by an update.
    static let protectedNames: Set<String> = ["bn_watchdog.py"]
    static let maxFiles = 40
    static let maxFileSize = 1_500_000
    static let maxTotal = 6_000_000

    /// Only the companion's own modules and its launcher: no folders, no other file types, nothing that reaches out of its folder.
    static func isAllowedName(_ name: String) -> Bool {
        if protectedNames.contains(name) { return false }
        if name == "run.cmd" { return true }
        guard name.hasSuffix(".py"), name.count <= 44 else { return false }
        return name.dropLast(3).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } && name.count > 3
    }

    /// One short name for a set of files: the same files give the same name on both sides, whatever the order.
    static func build(of files: [String: Data]) -> String {
        var hasher = SHA256()
        for name in files.keys.sorted() {
            let digest = SHA256.hash(data: files[name]!).map { String(format: "%02x", $0) }.joined()
            hasher.update(data: Data("\(name)\n\(digest)\n".utf8))
        }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The message that carries an update: the build name and every file, base64 inside JSON.
    static func message(files: [String: Data]) -> Data? {
        let encoded = files.mapValues { $0.base64EncodedString() }
        return try? JSONSerialization.data(withJSONObject: ["build": build(of: files), "files": encoded])
    }

    enum Decision: Equatable {
        case send
        case upToDate
        case off
        case nothingToSend
        /// The PC's companion predates updating: it has to be installed by hand once.
        case pcTooOld
        case pcRefuses
        /// This very build was tried before and the PC went back to its old version.
        case triedBefore
    }

    /// What to do when the PC connects. `force` is the "Update now" button: it ignores the automatic switch and a failed earlier try.
    static func decide(pcBuild: String?, pcAllows: Bool?, bundled: String?, failedBuild: String, automatic: Bool, force: Bool) -> Decision {
        guard let bundled else { return .nothingToSend }
        guard let pcBuild else { return .pcTooOld }
        if pcBuild == bundled { return .upToDate }
        if pcAllows == false { return .pcRefuses }
        if !automatic && !force { return .off }
        if failedBuild == bundled && !force { return .triedBefore }
        return .send
    }

    /// The companion files the Mac app carries (the folder added to its resources), already filtered.
    static func bundledFiles(in directory: URL? = Bundle.main.resourceURL?.appendingPathComponent("windows")) -> [String: Data] {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [:] }
        var files: [String: Data] = [:]
        for name in names where isAllowedName(name) {
            if let data = try? Data(contentsOf: directory.appendingPathComponent(name)), data.count <= maxFileSize { files[name] = data }
        }
        return files.count <= maxFiles && files.values.reduce(0, { $0 + $1.count }) <= maxTotal ? files : [:]
    }
}
