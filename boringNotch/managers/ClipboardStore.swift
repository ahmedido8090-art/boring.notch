//
//  ClipboardStore.swift
//  boringNotch
//
//  Optional on-disk copy of the clipboard history. Everything is sealed with
//  AES-GCM; the key lives in the Keychain, the file in Application Support
//  (not Caches, which macOS purges when the disk is nearly full). If the
//  Keychain cannot be reached nothing is written at all.
//

import CryptoKit
import Foundation
import Security

struct StoredClip: Codable {
    enum Kind: String, Codable { case text, image, files }
    var kind: Kind
    var date: Date
    var text: String?
    var imagePNG: Data?
    var paths: [String]?
    var source: String?
    var pinned: Bool = false
}

enum ClipboardStore {
    /// Images larger than this are not kept on disk.
    static let maxImageBytes = 1_500_000

    private static let service = "theboringteam.boringnotch.clipboard"
    private static let account = "history-key"

    private static var fileURL: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let folder = base.appendingPathComponent("BoringNotch", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("clipboard-history.enc")
    }

    // MARK: Key

    private static func loadOrCreateKey() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
    }

    // MARK: Read / write

    static func save(_ clips: [StoredClip]) {
        guard let url = fileURL, let key = loadOrCreateKey(),
              let json = try? JSONEncoder().encode(clips),
              let sealed = try? AES.GCM.seal(json, using: key).combined
        else { return }
        try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func load() -> [StoredClip] {
        guard let url = fileURL, let sealed = try? Data(contentsOf: url), let key = loadOrCreateKey(),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let json = try? AES.GCM.open(box, using: key)
        else { return [] }
        return (try? JSONDecoder().decode([StoredClip].self, from: json)) ?? []
    }

    static func wipe() {
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
    }
}
