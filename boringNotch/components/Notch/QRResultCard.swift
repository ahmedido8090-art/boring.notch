//
//  QRResultCard.swift
//  boringNotch
//
//  A QR code shown over the notch's content, with copy, save and close. Used by Search and Tools.
//

import AppKit
import SwiftUI

struct QRResultCard: View {
    let image: NSImage
    let onCopied: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: image).resizable().interpolation(.none).frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 6) {
                Text("Scan with your phone").font(.system(size: 12, weight: .semibold))
                Button("Copy image") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    onCopied()
                }
                Button("Save…", action: save)
                Button("Close", action: onClose)
            }
            .buttonStyle(.borderless).font(.caption)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15)))
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "QR Code.png"
        panel.allowedContentTypes = [.png]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, let data = QRTools.pngData(image) else { return }
        try? data.write(to: url)
    }
}
