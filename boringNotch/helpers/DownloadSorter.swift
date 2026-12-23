//
//  DownloadSorter.swift
//  boringNotch
//
//  Optional tidy-up: a finished browser download that sits directly in
//  ~/Downloads moves into a folder by type (Images, Documents, ...). Opt-in.
//

import Foundation
import UniformTypeIdentifiers

enum DownloadSorter {
    enum Category: String, CaseIterable {
        case images = "Images", documents = "Documents", archives = "Archives", installers = "Installers"
        case video = "Video", audio = "Audio", other = "Other"
    }

    static func category(forExtension ext: String) -> Category {
        let ext = ext.lowercased()
        if ["dmg", "pkg", "app", "iso", "mpkg"].contains(ext) { return .installers }
        if ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"].contains(ext) { return .archives }
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) {
            return .documents
        }
        if ["doc", "docx", "pages", "key", "numbers", "xls", "xlsx", "ppt", "pptx", "rtf", "epub"].contains(ext) { return .documents }
        return .other
    }

    /// Only files directly inside the downloads folder are touched, never anything already in a subfolder.
    static func shouldSort(_ url: URL, downloads: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == downloads.standardizedFileURL.path && !url.hasDirectoryPath
    }

    static func destinationFolder(for url: URL, downloads: URL) -> URL {
        downloads.appendingPathComponent(category(forExtension: url.pathExtension).rawValue, isDirectory: true)
    }
}
