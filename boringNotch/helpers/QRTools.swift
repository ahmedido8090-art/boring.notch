//
//  QRTools.swift
//  boringNotch
//
//  Make a QR code from text, and read one from an image. Reading uses an image you
//  already have (on the clipboard, or a file) because looking at the live screen would
//  need Screen Recording permission, which this app deliberately doesn't ask for.
//  Take a screenshot to the clipboard (⌃⌘⇧4) and scan that.
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Defaults
import Vision

enum QRTools {
    // (UI lives in the search panel.)
    /// A crisp QR code for `text`, scaled up without blurring. nil when the text is empty or too long.
    static func generate(_ text: String, points: CGFloat = 220) -> NSImage? {
        guard !text.isEmpty, text.utf8.count <= 1800 else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, floor(points / output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // White quiet zone around the code so phones can read it on a dark background.
        let margin: CGFloat = 4 * scale
        let canvas = scaled.extent.insetBy(dx: -margin, dy: -margin)
        let padded = scaled.composited(over: CIImage(color: .white).cropped(to: canvas))
        let context = CIContext()
        guard let cg = context.createCGImage(padded, from: canvas) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: canvas.width, height: canvas.height))
    }

    /// The text of every QR code found in the image.
    static func decode(_ image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    static func decode(_ image: NSImage) -> [String] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        return decode(cg)
    }

    /// What the scan found, as one line for a message ("https://…" or a count).
    static func summary(of codes: [String]) -> String {
        switch codes.count {
        case 0: String(localized: "No QR code found")
        case 1: codes[0]
        default: String(localized: "\(codes.count) QR codes found")
        }
    }

    static func pngData(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

extension Defaults.Keys {
    /// Where "send to my iPhone" goes: your own phone number or Apple ID email.
    static let selfMessageRecipient = Key<String>("selfMessageRecipient", default: "")
}
