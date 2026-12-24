//
//  VisualizerRenderTests.swift
//  boringNotchTests
//
//  Renders every style offscreen from a synthetic spectrum, so a style that draws nothing
//  (or draws outside its strip) fails a test instead of being found by eye. When
//  VIZ_OUT is set, also writes a contact sheet PNG there.
//

import SwiftUI
import XCTest

@testable import boringNotch

@MainActor
final class VisualizerRenderTests: XCTestCase {
    private let size = CGSize(width: 220, height: NotchBarsVisualizer.totalHeight)

    /// `gap` is the lyric gap in points; bars inside it are hidden the way the engine hides them.
    private func frame(count: Int, beat: Float, gap: CGFloat = 0) -> VisualizerFrame {
        let levels = (0..<count).map { i -> Float in
            let u = Float(i) / Float(count - 1)
            return min(1, max(0.05, 0.85 * exp(-3 * u) + 0.25 * abs(sin(u * 14)) + 0.1))
        }
        let visible = (0..<count).map { i -> Bool in
            let fromCenter = abs(CGFloat(i) / CGFloat(count - 1) - 0.5) * 2
            return !(gap > 0 && fromCenter < gap / size.width)
        }
        return VisualizerFrame(levels: levels, peaks: levels.map { min(1, $0 + 0.12) }, visible: visible,
                               beat: beat, gain: 1, hueShift: 0, drop: 0)
    }

    private func render(_ style: NotchVisualizerStyle, gap: CGFloat = 0, scale: CGFloat = 3) -> CGImage? {
        let view = NotchBarsVisualizer()
        let count = 40
        let extras = VisualizerExtras()
        let palette = VisualizerPalette(primary: NSColor(hue: 0.55, saturation: 0.8, brightness: 1, alpha: 1),
                                        secondary: NSColor(hue: 0.85, saturation: 0.8, brightness: 1, alpha: 1), hueShift: 0, beat: 0.3)
        // Warm the stateful styles up with a second of fake time, with a beat every half second.
        var t = 100.0
        for step in 0..<90 {
            t += 1.0 / 60
            let beat: Float = step % 30 == 0 ? 1 : max(0, 1 - Float(step % 30) / 10)
            extras.update(style: style, frame: frame(count: count, beat: beat), now: t, size: size,
                          tipY: { Double(2 + 14 * CGFloat($0)) }, x: { Double(10 + CGFloat($0) * 5) })
        }
        let f = frame(count: count, beat: 0.6, gap: gap)
        let content = ZStack(alignment: .top) {
            Color.black
            Canvas { context, canvasSize in
                var ctx = context
                view.draw(f, style: style, palette: palette, count: count, now: t, extras: extras, cover: nil, barColors: nil, soft: nil,
                          gap: gap, in: &ctx, size: canvasSize)
            }
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        return renderer.cgImage
    }

    func testEveryStyleDrawsSomethingInsideItsStrip() throws {
        var sheet: [(String, CGImage)] = []
        for style in NotchVisualizerStyle.allCases {
            let image = try XCTUnwrap(render(style), "\(style) did not render")
            // Count lit pixels: a style that draws nothing leaves the black background untouched.
            let lit = litPixels(image)
            XCTAssertGreaterThan(lit, 200, "\(style) drew almost nothing (\(lit) lit pixels)")
            sheet.append((style.localizedName, image))
        }
        // The test host is sandboxed, so the sheet goes to its own temp folder.
        writeSheet(sheet, to: NSTemporaryDirectory() + "viz")
    }

    /// With lyrics showing, the middle of the strip belongs to the words: no style may draw there,
    /// and every style must still draw beside it.
    func testNoStyleDrawsThroughTheLyricGap() throws {
        let gap: CGFloat = 100
        var sheet: [(String, CGImage)] = []
        for style in NotchVisualizerStyle.allCases {
            let image = try XCTUnwrap(render(style, gap: gap), "\(style) did not render")
            // Leave the 12 pt fade at each edge out of the check.
            let inner = (size.width - gap) / 2 * 3 + 12 * 3
            let inside = litPixels(image, xRange: Int(inner)..<Int(size.width * 3 - inner))
            let outside = litPixels(image)
            XCTAssertLessThan(inside, 12, "\(style) draws \(inside) lit pixels through the lyric gap")
            XCTAssertGreaterThan(outside, 150, "\(style) vanished when the gap opened (\(outside))")
            sheet.append((style.localizedName, image))
        }
        writeSheet(sheet, to: NSTemporaryDirectory() + "viz-gap")
    }

    private func litPixels(_ image: CGImage, xRange: Range<Int>? = nil) -> Int {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bpp = image.bitsPerPixel / 8
        var count = 0
        for y in 0..<image.height {
            for x in (xRange ?? 0..<image.width) {
                let o = y * image.bytesPerRow + x * bpp
                if Int(bytes[o]) + Int(bytes[o + 1]) + Int(bytes[o + 2]) > 90 { count += 1 }
            }
        }
        return count
    }

    private func writeSheet(_ items: [(String, CGImage)], to folder: String) {
        let rowHeight = CGFloat(size.height * 3 + 22)
        let width = CGFloat(size.width * 3)
        let sheet = VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(items[i].0).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
                    Image(decorative: items[i].1, scale: 1)
                }
                .frame(width: width, height: rowHeight, alignment: .topLeading)
            }
        }
        .background(Color(white: 0.12))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        guard let cg = renderer.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/styles.png"))
        NSLog("VIZ_SHEET \(folder)/styles.png")
    }
}
