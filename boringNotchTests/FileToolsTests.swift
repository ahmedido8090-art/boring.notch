//
//  FileToolsTests.swift
//  boringNotchTests
//

import AppKit
import PDFKit
import UniformTypeIdentifiers
import XCTest

@testable import boringNotch

@MainActor
final class FileToolsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileToolsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makePNG(_ name: String, size: Int = 200) throws -> URL {
        let image = NSImage(size: NSSize(width: size, height: size / 2), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill(); return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let url = folder.appendingPathComponent(name)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    private func makePDF(_ name: String, pages: Int) throws -> URL {
        let doc = PDFDocument()
        for i in 0..<pages {
            let image = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
            doc.insert(PDFPage(image: image)!, at: i)
        }
        let url = folder.appendingPathComponent(name)
        XCTAssertTrue(doc.write(to: url))
        return url
    }

    func testOptionsDependOnFileTypes() throws {
        let png = try makePNG("a.png")
        let options = FileConverter.options(for: [png])
        XCTAssertFalse(options.contains(.imageFormat(.png)), "no point converting PNG to PNG")
        XCTAssertTrue(options.contains(.imageFormat(.jpeg)))
        XCTAssertTrue(options.contains(.resize(maxPixels: 1024)))
        XCTAssertFalse(options.contains(.mergePDFs))

        let a = try makePDF("a.pdf", pages: 1), b = try makePDF("b.pdf", pages: 2)
        XCTAssertEqual(FileConverter.options(for: [a, b]), [.mergePDFs])
        XCTAssertTrue(FileConverter.options(for: [a]).isEmpty)
        XCTAssertTrue(FileConverter.options(for: [png, a]).isEmpty)
    }

    func testConvertToJPEGAndResize() throws {
        let png = try makePNG("pic.png", size: 400)
        let jpg = try FileConverter.convert(png, to: .jpeg, maxPixels: nil, in: folder)
        XCTAssertEqual(jpg.pathExtension, "jpeg")
        XCTAssertNotNil(NSImage(contentsOf: jpg))

        let small = try FileConverter.convert(png, to: .png, maxPixels: 100, in: folder, suffix: " 100px")
        let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: small)))
        XCTAssertEqual(max(rep.pixelsWide, rep.pixelsHigh), 100)
    }

    func testMergePDFsAndImagesToPDF() throws {
        let merged = try FileConverter.mergePDFs([makePDF("a.pdf", pages: 1), makePDF("b.pdf", pages: 2)], in: folder)
        XCTAssertEqual(PDFDocument(url: merged)?.pageCount, 3)
        let pdf = try FileConverter.imagesToPDF([makePNG("x.png"), makePNG("y.png")], in: folder)
        XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 2)
    }

    func testUndoMoveAndCopy() throws {
        let source = folder.appendingPathComponent("src", isDirectory: true)
        let target = folder.appendingPathComponent("dst", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let original = source.appendingPathComponent("note.txt")
        try "hi".write(to: original, atomically: true, encoding: .utf8)

        // A real move goes back where it came from.
        let moved = target.appendingPathComponent("note.txt")
        try FileManager.default.moveItem(at: original, to: moved)
        XCTAssertTrue(FileActions.undo([MoveRecord(from: original, to: moved, copied: false)]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))

        // A fall-back copy leaves the original alone and removes the copy.
        let copy = target.appendingPathComponent("note.txt")
        try FileManager.default.copyItem(at: original, to: copy)
        XCTAssertTrue(FileActions.undo([MoveRecord(from: original, to: copy, copied: true)]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testDownloadSorter() {
        XCTAssertEqual(DownloadSorter.category(forExtension: "JPG"), .images)
        XCTAssertEqual(DownloadSorter.category(forExtension: "pdf"), .documents)
        XCTAssertEqual(DownloadSorter.category(forExtension: "zip"), .archives)
        XCTAssertEqual(DownloadSorter.category(forExtension: "dmg"), .installers)
        XCTAssertEqual(DownloadSorter.category(forExtension: "mp4"), .video)
        XCTAssertEqual(DownloadSorter.category(forExtension: "mp3"), .audio)
        XCTAssertEqual(DownloadSorter.category(forExtension: "qqqq"), .other)

        let downloads = URL(fileURLWithPath: "/Users/x/Downloads")
        XCTAssertTrue(DownloadSorter.shouldSort(downloads.appendingPathComponent("a.pdf"), downloads: downloads))
        XCTAssertFalse(DownloadSorter.shouldSort(downloads.appendingPathComponent("Docs/a.pdf"), downloads: downloads))
    }
}
