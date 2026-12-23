//
//  FileConverter.swift
//  boringNotch
//
//  Conversions offered after a file lands on the drop zone: image format
//  (HEIC → JPEG and friends), resizing, images → PDF and PDF merging. Results
//  go to ~/Downloads (the app can write there; a dropped file only grants
//  access to the file itself, not its folder). Uses ImageIO and PDFKit only.
//

import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ConversionOption: Equatable, Identifiable {
    case imageFormat(UTType)
    case resize(maxPixels: Int)
    case imagesToPDF
    case mergePDFs

    var id: String {
        switch self {
        case .imageFormat(let type): "format-\(type.identifier)"
        case .resize(let px): "resize-\(px)"
        case .imagesToPDF: "images-pdf"
        case .mergePDFs: "merge-pdf"
        }
    }

    var title: String {
        switch self {
        case .imageFormat(let type): String(localized: "Convert to \(type.preferredFilenameExtension?.uppercased() ?? "image")")
        case .resize(let px): String(localized: "Resize to \(px) px wide or tall")
        case .imagesToPDF: String(localized: "Combine into one PDF")
        case .mergePDFs: String(localized: "Merge PDFs")
        }
    }
}

enum FileConverter {
    static let formats: [UTType] = [.jpeg, .png, .heic, .tiff]
    static let sizes = [1024, 2048, 4096]

    private static func type(of url: URL) -> UTType? {
        UTType(filenameExtension: url.pathExtension.lowercased())
    }

    static func isImage(_ url: URL) -> Bool { type(of: url)?.conforms(to: .image) == true }
    static func isPDF(_ url: URL) -> Bool { type(of: url)?.conforms(to: .pdf) == true }

    /// What can be done with these files, in menu order. Empty when nothing applies.
    static func options(for urls: [URL]) -> [ConversionOption] {
        var result: [ConversionOption] = []
        let images = urls.filter(isImage)
        if !images.isEmpty && images.count == urls.count {
            let current = Set(images.compactMap(type(of:)))
            result += formats.filter { !(current.count == 1 && current.contains($0)) }.map { .imageFormat($0) }
            result += sizes.map { .resize(maxPixels: $0) }
            result.append(.imagesToPDF)
        }
        if urls.count > 1, urls.allSatisfy(isPDF) { result.append(.mergePDFs) }
        return result
    }

    /// The folder results are written to: the real ~/Downloads.
    static var outputFolder: URL { DownloadWatcher.downloadsFolder }

    /// Runs a conversion off the main thread; returns the files it created.
    static func run(_ option: ConversionOption, on urls: [URL]) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) {
            let folder = outputFolder
            switch option {
            case .imageFormat(let target):
                return try urls.map { try convert($0, to: target, maxPixels: nil, in: folder) }
            case .resize(let px):
                return try urls.map { url in
                    let source = type(of: url) ?? .jpeg
                    return try convert(url, to: source, maxPixels: px, in: folder, suffix: " \(px)px")
                }
            case .imagesToPDF:
                return [try imagesToPDF(urls, in: folder)]
            case .mergePDFs:
                return [try mergePDFs(urls, in: folder)]
            }
        }.value
    }

    // MARK: Implementations

    static func convert(_ url: URL, to target: UTType, maxPixels: Int?, in folder: URL, suffix: String = "") throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw FileActionError.failed("Couldn't read the image") }
        let image: CGImage?
        if let maxPixels {
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ] as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image else { throw FileActionError.failed("Couldn't decode the image") }
        let ext = target.preferredFilenameExtension ?? "img"
        let name = url.deletingPathExtension().lastPathComponent + suffix + "." + ext
        let destination = FileActions.uniqueDestination(for: name, in: folder)
        guard let sink = CGImageDestinationCreateWithURL(destination as CFURL, target.identifier as CFString, 1, nil) else {
            throw FileActionError.failed("This Mac can't write \(ext.uppercased())")
        }
        CGImageDestinationAddImage(sink, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(sink) else { throw FileActionError.failed("Couldn't write the file") }
        return destination
    }

    static func imagesToPDF(_ urls: [URL], in folder: URL) throws -> URL {
        let document = PDFDocument()
        for url in urls {
            guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else { continue }
            document.insert(page, at: document.pageCount)
        }
        guard document.pageCount > 0 else { throw FileActionError.failed("No readable images") }
        let name = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent + ".pdf" : "Images.pdf"
        let destination = FileActions.uniqueDestination(for: name, in: folder)
        guard document.write(to: destination) else { throw FileActionError.failed("Couldn't write the PDF") }
        return destination
    }

    static func mergePDFs(_ urls: [URL], in folder: URL) throws -> URL {
        let merged = PDFDocument()
        for url in urls {
            guard let document = PDFDocument(url: url) else { continue }
            for index in 0..<document.pageCount {
                if let page = document.page(at: index)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
            }
        }
        guard merged.pageCount > 0 else { throw FileActionError.failed("No readable PDFs") }
        let destination = FileActions.uniqueDestination(for: "Merged.pdf", in: folder)
        guard merged.write(to: destination) else { throw FileActionError.failed("Couldn't write the PDF") }
        return destination
    }
}
