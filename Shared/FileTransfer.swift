//
//  FileTransfer.swift
//  Shared
//
//  Sending a file over the link: small numbered chunks, a hash at the end, and a name that can't escape its folder.
//

import Foundation

enum PCFile {
    static let chunkSize = 64 * 1024
    /// Refuse anything bigger than this (also bounds what a wrong or hostile offer could ask the disk for).
    static let maxSize: Int64 = 8 * 1024 * 1024 * 1024
    static let maxOffersAtOnce = 4

    private static let reserved: Set<String> = Set(["CON", "PRN", "AUX", "NUL"] + (1...9).flatMap { ["COM\($0)", "LPT\($0)"] })

    /// The last part of a name, with nothing that Windows or the Mac would treat specially.
    static func safeName(_ raw: String) -> String {
        var name = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        name = String(name.unicodeScalars.filter { $0.value >= 32 && !"<>:\"|?*".unicodeScalars.contains($0) })
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " .")).replacingOccurrences(of: "..", with: "_")
        if name.count > 120 {
            let ext = (name as NSString).pathExtension
            let stem = String((name as NSString).deletingPathExtension.prefix(100))
            name = ext.isEmpty || ext.count > 12 ? String(name.prefix(120)) : stem + "." + ext
        }
        let stem = (name as NSString).deletingPathExtension.uppercased()
        if name.isEmpty { return "file" }
        if reserved.contains(stem) { return "_" + name }
        return name
    }

    /// `name`, or `name (1)`, `name (2)`… until nothing by that name exists.
    static func uniqueName(_ name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var n = 1
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    /// 4 bytes id, 8 bytes offset (both big-endian), then the bytes.
    static func chunk(id: UInt32, offset: UInt64, bytes: Data) -> Data {
        var out = Data(capacity: 12 + bytes.count)
        var i = id.bigEndian, o = offset.bigEndian
        withUnsafeBytes(of: &i) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &o) { out.append(contentsOf: $0) }
        out.append(bytes)
        return out
    }

    static func parseChunk(_ payload: Data) -> (id: UInt32, offset: UInt64, bytes: Data)? {
        guard payload.count > 12 else { return nil }
        let base = payload.startIndex
        let id = payload[base..<base + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let offset = payload[base + 4..<base + 12].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return (id, offset, Data(payload[(base + 12)...]))
    }
}
