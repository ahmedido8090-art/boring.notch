//
//  ArtworkAnalyzerTests.swift
//  boringNotchTests
//

import CoreGraphics
import XCTest

@testable import boringNotch

final class ArtworkAnalyzerTests: XCTestCase {
    /// A 64×64 image whose pixel colours come from `color(x, y)`.
    private func image(_ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
        let n = 64
        var data = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n { for x in 0..<n {
            let (r, g, b) = color(x, y)
            let i = (y * n + x) * 4
            data[i] = r; data[i + 1] = g; data[i + 2] = b
        } }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    func testSolidColourIsSmoothWithOneColour() throws {
        let profile = try XCTUnwrap(ArtworkAnalyzer.analyze(image { _, _ in (200, 40, 40) }))
        XCTAssertEqual(profile.texture, .smooth)
        XCTAssertEqual(profile.palette.count, 1)
        XCTAssertEqual(profile.palette[0].r, 200.0 / 255, accuracy: 0.03)
        XCTAssertEqual(profile.strips.count, ArtworkAnalyzer.stripCount)
    }

    func testStripsFollowTheCover() throws {
        // Left half red, right half blue.
        let profile = try XCTUnwrap(ArtworkAnalyzer.analyze(image { x, _ in x < 32 ? (255, 0, 0) : (0, 0, 255) }))
        XCTAssertGreaterThan(profile.stripColor(at: 0.05).r, 0.9)
        XCTAssertGreaterThan(profile.stripColor(at: 0.95).b, 0.9)
        XCTAssertEqual(profile.palette.count, 2)
    }

    func testTextures() throws {
        let blocks = try XCTUnwrap(ArtworkAnalyzer.analyze(image { x, y in ((x / 16 + y / 16) % 2 == 0) ? (255, 255, 255) : (0, 0, 0) }))
        XCTAssertEqual(blocks.texture, .sharp)
        var seed: UInt64 = 42
        let noise = try XCTUnwrap(ArtworkAnalyzer.analyze(image { _, _ in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8(truncatingIfNeeded: seed >> 56)
            return (v, v, v)
        }))
        XCTAssertEqual(noise.texture, .grainy)
        let gradient = try XCTUnwrap(ArtworkAnalyzer.analyze(image { x, _ in (UInt8(x * 4), UInt8(x * 2), 120) }))
        XCTAssertTrue([.smooth, .painterly].contains(gradient.texture), "\(gradient.texture)")
    }

    func testIntensityCalmForDarkMutedLivelyForVivid() throws {
        let dark = try XCTUnwrap(ArtworkAnalyzer.analyze(image { _, _ in (30, 30, 34) }))
        let vivid = try XCTUnwrap(ArtworkAnalyzer.analyze(image { _, _ in (255, 40, 120) }))
        XCTAssertLessThan(dark.intensity, 0.8)
        XCTAssertGreaterThan(vivid.intensity, 1.1)
    }

    func testBlendInterpolates() throws {
        let red = try XCTUnwrap(ArtworkAnalyzer.analyze(image { _, _ in (255, 0, 0) }))
        let blue = try XCTUnwrap(ArtworkAnalyzer.analyze(image { _, _ in (0, 0, 255) }))
        let half = ArtworkProfile.blend(red, blue, 0.5)
        XCTAssertEqual(half.stripColor(at: 0.5).r, 0.5, accuracy: 0.05)
        XCTAssertEqual(half.stripColor(at: 0.5).b, 0.5, accuracy: 0.05)
        XCTAssertEqual(ArtworkProfile.blend(red, blue, 0).strips, red.strips)
    }
}

final class TextRecognitionTests: XCTestCase {
    func testReadsRenderedText() throws {
        let size = NSSize(width: 600, height: 160)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 56, weight: .bold), .foregroundColor: NSColor.black]
            NSAttributedString(string: "Code 482910", attributes: attributes).draw(at: NSPoint(x: 24, y: 48))
            return true
        }
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        // Vision can come back empty or garbled while the machine is busy running the other tests.
        var text = ""
        for _ in 0..<3 where !text.contains("482910") {
            text = TextRecognition.text(in: cg) ?? ""
        }
        XCTAssertTrue(text.contains("482910"), text)
    }

    func testBlankImageHasNoText() throws {
        let image = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill(); return true
        }
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertNil(TextRecognition.text(in: cg))
    }
}
