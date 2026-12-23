//
//  VisualizerColoring.swift
//  boringNotch
//
//  How the visualizer wears the album cover: each bar takes the colour of the
//  strip of artwork above it, blended with a bass-to-treble ramp through the
//  cover's palette (darkest colour for the lows, lightest for the highs);
//  beats and drops flash toward the cover's own accent colour instead of white;
//  and when the track changes the old cover's colours melt into the new ones.
//

import Foundation

/// Cross-fades between successive cover profiles.
struct ArtworkTransition {
    static let duration = 1.0

    private var from: ArtworkProfile?
    private var to: ArtworkProfile?
    private var start = 0.0

    /// Feed the current cover every frame; returns the (possibly half-faded) profile to draw with.
    mutating func update(_ profile: ArtworkProfile?, now: Double) -> ArtworkProfile? {
        if profile != to {
            from = current(now)
            to = profile
            start = now
        }
        return current(now)
    }

    private func current(_ now: Double) -> ArtworkProfile? {
        guard let to else { return nil }
        guard let from else { return to }
        let t = (now - start) / Self.duration
        if t >= 1 { return to }
        let eased = t * t * (3 - 2 * t)
        return ArtworkProfile.blend(from, to, max(0, eased))
    }
}

enum VisualizerColoring {
    /// One colour per bar.
    /// - Parameters:
    ///   - hueShift: fraction of the colour wheel the palette has drifted.
    ///   - flash: 0…1, how far to pull toward the accent colour (beat and drop energy).
    static func barColors(profile: ArtworkProfile, count: Int, mirrored: Bool, hueShift: Double, flash: Double) -> [RGB] {
        let ramp = profile.palette.sorted { $0.luminance < $1.luminance }
        let flashTarget = RGB.mix(profile.accent, RGB(r: 1, g: 1, b: 1), 0.3)
        return (0..<count).map { index in
            let u = count > 1 ? Double(index) / Double(count - 1) : 0.5
            let rampPosition = mirrored ? abs(u - 0.5) * 2 : u
            let blended = RGB.mix(profile.stripColor(at: u), ArtworkProfile.sample(ramp, at: rampPosition), 0.45)
            return RGB.mix(vivid(blended, hueShift: hueShift), flashTarget, flash)
        }
    }

    /// Lifts a cover colour so it reads on the black notch, without repainting it:
    /// saturated colours get a touch more punch, greys stay grey.
    static func vivid(_ color: RGB, hueShift: Double) -> RGB {
        let hsb = color.hsb
        let saturation = hsb.s < 0.12 ? hsb.s : min(1, max(0.55, hsb.s * 1.2))
        return RGB(h: hsb.h + hueShift, s: saturation, b: max(0.72, hsb.b))
    }
}
