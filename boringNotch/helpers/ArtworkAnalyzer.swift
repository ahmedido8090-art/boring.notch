//
//  ArtworkAnalyzer.swift
//  boringNotch
//
//  Reads an album cover into what the visualizer needs to look like it belongs
//  to it: a handful of distinct colours, the average colour of each vertical
//  strip (so a bar can wear the colour of the part of the cover above it), how
//  bright and saturated the cover is, and what its surface is like (smooth,
//  painterly, hard-edged or grainy). Pure functions over pixels, so it can be
//  tested with generated images.
//

import AppKit
import CoreGraphics
import Foundation

struct RGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        let t = min(max(t, 0), 1)
        return RGB(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
    }

    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    var hsb: (h: Double, s: Double, b: Double) {
        let maxC = max(r, g, b), minC = min(r, g, b)
        let delta = maxC - minC
        var h = 0.0
        if delta > 0 {
            switch maxC {
            case r: h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            case g: h = (b - r) / delta + 2
            default: h = (r - g) / delta + 4
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    init(h: Double, s: Double, b: Double) {
        let hue = (h - floor(h)) * 6
        let c = b * s
        let x = c * (1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1))
        let m = b - c
        let (r1, g1, b1): (Double, Double, Double)
        switch Int(hue) {
        case 0: (r1, g1, b1) = (c, x, 0)
        case 1: (r1, g1, b1) = (x, c, 0)
        case 2: (r1, g1, b1) = (0, c, x)
        case 3: (r1, g1, b1) = (0, x, c)
        case 4: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        self.init(r: r1 + m, g: g1 + m, b: b1 + m)
    }

    func distance(to other: RGB) -> Double {
        let dr = r - other.r, dg = g - other.g, db = b - other.b
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}

struct ArtworkProfile: Equatable {
    enum Texture: Equatable {
        /// Flat colour or soft gradients.
        case smooth
        /// Soft detail: photos, paintings.
        case painterly
        /// Clear hard edges: graphic design, typography.
        case sharp
        /// Dense speckle: film grain, noise, halftone.
        case grainy
    }

    /// Distinct colours, most prominent first (1–5).
    var palette: [RGB]
    /// Average colour of each vertical strip, left to right.
    var strips: [RGB]
    var brightness: Double
    var saturation: Double
    var texture: Texture

    /// How lively the visualizer should be for this cover: dark or muted covers
    /// get a calm, low-glow look; bright saturated ones a punchier one (≈0.6…1.3).
    var intensity: Double {
        let vividness = saturation * 0.6 + brightness * 0.4
        return 0.6 + 0.7 * min(max(vividness / 0.8, 0), 1)
    }

    /// The most vivid palette colour — what beats and drops flash toward.
    var accent: RGB {
        palette.max { $0.hsb.s * $0.hsb.b < $1.hsb.s * $1.hsb.b } ?? RGB(r: 1, g: 1, b: 1)
    }

    /// Colour of the strip under position `u` (0…1), interpolated.
    func stripColor(at u: Double) -> RGB {
        Self.sample(strips, at: u)
    }

    static func sample(_ colors: [RGB], at u: Double) -> RGB {
        guard let first = colors.first else { return RGB(r: 1, g: 1, b: 1) }
        guard colors.count > 1 else { return first }
        let scaled = min(max(u, 0), 1) * Double(colors.count - 1)
        let lower = Int(scaled)
        return RGB.mix(colors[lower], colors[min(lower + 1, colors.count - 1)], scaled - Double(lower))
    }

    /// Cross-fade between two covers (`t` 0 = `a`, 1 = `b`).
    static func blend(_ a: ArtworkProfile, _ b: ArtworkProfile, _ t: Double) -> ArtworkProfile {
        func mixList(_ x: [RGB], _ y: [RGB], count: Int) -> [RGB] {
            (0..<count).map { i in
                let u = count > 1 ? Double(i) / Double(count - 1) : 0
                return RGB.mix(sample(x, at: u), sample(y, at: u), t)
            }
        }
        return ArtworkProfile(
            palette: mixList(a.palette, b.palette, count: max(a.palette.count, b.palette.count)),
            strips: mixList(a.strips, b.strips, count: max(a.strips.count, b.strips.count)),
            brightness: a.brightness + (b.brightness - a.brightness) * t,
            saturation: a.saturation + (b.saturation - a.saturation) * t,
            texture: t < 0.5 ? a.texture : b.texture)
    }
}

enum ArtworkAnalyzer {
    private static let side = 64
    static let stripCount = 24

    static func analyze(_ image: NSImage) -> ArtworkProfile? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return analyze(cg)
    }

    static func analyze(_ image: CGImage) -> ArtworkProfile? {
        guard let pixels = rgbaPixels(of: image) else { return nil }
        let n = side
        var colors = [RGB](repeating: RGB(r: 0, g: 0, b: 0), count: n * n)
        var lum = [Double](repeating: 0, count: n * n)
        for i in 0..<(n * n) {
            let a = Double(pixels[i * 4 + 3]) / 255
            // Premultiplied → straight colour (transparent pixels count as black).
            func channel(_ v: UInt8) -> Double { a > 0 ? min(1, Double(v) / 255 / a) : 0 }
            let color = RGB(r: channel(pixels[i * 4]), g: channel(pixels[i * 4 + 1]), b: channel(pixels[i * 4 + 2]))
            colors[i] = color
            lum[i] = color.luminance
        }

        let meanBrightness = colors.reduce(0) { $0 + $1.hsb.b } / Double(colors.count)
        let meanSaturation = colors.reduce(0) { $0 + $1.hsb.s } / Double(colors.count)

        return ArtworkProfile(
            palette: palette(from: colors),
            strips: strips(from: colors),
            brightness: meanBrightness,
            saturation: meanSaturation,
            texture: texture(from: lum))
    }

    /// A 40-pixel, smoothly scaled copy of the cover: stretched across the bars it reads as a
    /// blurred version of the art. Made once per track, never per frame.
    static func softImage(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 40
        guard let context = CGContext(
            data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let small = context.makeImage() else { return nil }
        return NSImage(cgImage: small, size: NSSize(width: n, height: n))
    }

    // MARK: Pixels

    private static func rgbaPixels(of image: CGImage) -> [UInt8]? {
        let n = side
        var data = [UInt8](repeating: 0, count: n * n * 4)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return ok ? data : nil
    }

    // MARK: Palette

    /// Quantise to 8×8×8 buckets, favour colourful ones, keep colours that look different.
    private static func palette(from colors: [RGB]) -> [RGB] {
        struct Bucket { var sum = RGB(r: 0, g: 0, b: 0); var weight = 0.0; var count = 0.0 }
        var buckets: [Int: Bucket] = [:]
        for color in colors {
            let key = Int(color.r * 7.99) << 6 | Int(color.g * 7.99) << 3 | Int(color.b * 7.99)
            let hsb = color.hsb
            let weight = 0.25 + hsb.s * hsb.b
            var bucket = buckets[key] ?? Bucket()
            bucket.sum = RGB(r: bucket.sum.r + color.r * weight, g: bucket.sum.g + color.g * weight, b: bucket.sum.b + color.b * weight)
            bucket.weight += weight
            bucket.count += 1
            buckets[key] = bucket
        }
        let ranked = buckets.values
            .map { (color: RGB(r: $0.sum.r / $0.weight, g: $0.sum.g / $0.weight, b: $0.sum.b / $0.weight), score: $0.weight) }
            .sorted { $0.score > $1.score }

        var chosen: [RGB] = []
        for candidate in ranked {
            if chosen.allSatisfy({ $0.distance(to: candidate.color) > 0.28 }) { chosen.append(candidate.color) }
            if chosen.count == 5 { break }
        }
        return chosen.isEmpty ? [RGB(r: 1, g: 1, b: 1)] : chosen
    }

    private static func strips(from colors: [RGB]) -> [RGB] {
        let n = side
        return (0..<stripCount).map { strip in
            let x0 = strip * n / stripCount, x1 = max(x0 + 1, (strip + 1) * n / stripCount)
            var sum = RGB(r: 0, g: 0, b: 0)
            var weight = 0.0
            for y in 0..<n {
                for x in x0..<x1 {
                    let c = colors[y * n + x]
                    // Colourful pixels speak louder than grey ones.
                    let w = 0.2 + c.hsb.s * c.hsb.b
                    sum = RGB(r: sum.r + c.r * w, g: sum.g + c.g * w, b: sum.b + c.b * w)
                    weight += w
                }
            }
            return RGB(r: sum.r / weight, g: sum.g / weight, b: sum.b / weight)
        }
    }

    // MARK: Texture

    private static func texture(from lum: [Double]) -> ArtworkProfile.Texture {
        let n = side
        var edgePixels = 0.0
        var gradientSum = 0.0
        var total = 0.0
        for y in 1..<(n - 1) {
            for x in 1..<(n - 1) {
                let dx = lum[y * n + x + 1] - lum[y * n + x - 1]
                let dy = lum[(y + 1) * n + x] - lum[(y - 1) * n + x]
                let gradient = (abs(dx) + abs(dy)) / 2
                gradientSum += gradient
                if gradient > 0.12 { edgePixels += 1 }
                total += 1
            }
        }
        let edgeDensity = edgePixels / total
        let meanGradient = gradientSum / total
        if edgeDensity > 0.5 { return .grainy }
        if edgeDensity > 0.07 && meanGradient > 0.04 { return .sharp }
        if meanGradient > 0.012 { return .painterly }
        return .smooth
    }
}
