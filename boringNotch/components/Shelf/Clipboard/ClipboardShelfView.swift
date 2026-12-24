//
//  ClipboardShelfView.swift
//  boringNotch
//
//  The shelf's Clipboard tab: a row of cards, newest last-copied first, with
//  pins, a search field, type-aware previews (links, colours, JSON, code) and
//  a right-click menu of one-tap clean-ups.
//

import AppKit
import Defaults
import SwiftUI

/// Sits in the panel's top-left corner, opposite the Files/Downloads/Clipboard switcher.
struct ClipboardSearchField: View {
    @ObservedObject private var history = ClipboardHistory.shared
    @EnvironmentObject private var vm: BoringViewModel
    @FocusState private var fieldFocused: Bool
    @State private var editing = false
    @State private var window: NSWindow?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").font(.system(size: 9, weight: .semibold))
            ZStack(alignment: .leading) {
                TextField("Search", text: $history.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .focused($fieldFocused)
                    .allowsHitTesting(editing)
                    .onSubmit { fieldFocused = false }
                    .onKeyPress(.escape) {
                        fieldFocused = false
                        return .handled
                    }
                // The notch window can't take key focus on its own, so a tap target in front
                // flips that on first (the same trick the Tasks field uses).
                if !editing {
                    Color.clear.contentShape(Rectangle()).onTapGesture { beginEditing() }
                }
            }
            .frame(width: 96)
            if !history.query.isEmpty {
                Button { history.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 10)) }
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(.white.opacity(editing ? 0.2 : 0.12)))
        .overlay(Capsule().stroke(editing ? Color.effectiveAccent : .clear, lineWidth: 1.5))
        .animation(.easeOut(duration: 0.15), value: editing)
        .padding(8)
        .background(BannerWindowReader { window = $0 })
        .onChange(of: fieldFocused) { _, focused in
            if !focused { endEditing() }
        }
        .onDisappear { endEditing() }
    }

    private func beginEditing() {
        guard !editing else { return }
        editing = true
        vm.isPopoverActive = true
        (window as? BoringNotchSkyLightWindow)?.wantsKeyForTextInput = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true }
    }

    private func endEditing() {
        guard editing else { return }
        editing = false
        (window as? BoringNotchSkyLightWindow)?.wantsKeyForTextInput = false
        vm.isPopoverActive = false
    }
}

struct ClipboardShelfView: View {
    @ObservedObject private var history = ClipboardHistory.shared
    @EnvironmentObject private var vm: BoringViewModel
    @Default(.clipboardQuickPaste) private var quickPaste

    var body: some View {
        Group {
            if let message = history.flashMessage {
                placeholder(LocalizedStringKey(message))
            } else if history.entries.isEmpty {
                placeholder(Defaults[.clipboardHistoryEnabled] ? "Things you copy show up here" : "Clipboard history is off (Settings > Shelf)")
            } else if history.visibleEntries.isEmpty {
                placeholder("No matches")
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(history.visibleEntries) { entry in
                            ClipCard(entry: entry, flashing: history.flashID == entry.id, slot: slot(of: entry))
                                // Cards ease in and out at the scroll edges instead of popping in.
                                .scrollTransition(axis: .horizontal) { content, phase in
                                    content
                                        .opacity(phase.isIdentity ? 1 : 0.0)
                                        .scaleEffect(phase.isIdentity ? 1 : 0.88)
                                }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.93), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                )
                .onHover { vm.isHoveringScrollable = $0 }
                .onDisappear { vm.isHoveringScrollable = false }
            }
        }
    }

    /// The ⌃⌥ number that pastes this entry (only meaningful while the list is unfiltered).
    private func slot(of entry: ClipEntry) -> Int? {
        guard quickPaste, history.query.isEmpty, let index = history.entries.firstIndex(of: entry), index < 9 else { return nil }
        return index + 1
    }

    private func placeholder(_ text: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "list.clipboard").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.gray)
        }
    }
}

private struct ClipCard: View {
    let entry: ClipEntry
    let flashing: Bool
    let slot: Int?
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 4) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    .privacyShielded()
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.system(size: 9))
                    Text(flashing ? String(localized: "Copied") : (entry.sourceApp ?? entry.date.formatted(date: .omitted, time: .shortened)))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let first = actions.first, !flashing {
                        Button { ClipActions.run(first) } label: {
                            HStack(spacing: 3) {
                                Image(systemName: first.symbol).font(.system(size: 8, weight: .bold))
                                Text(first.title.split(separator: " ").first.map(String.init) ?? first.title)
                                    .font(.system(size: 9, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.effectiveAccent.opacity(0.85)))
                        }
                        .buttonStyle(.plain)
                        .help(first.title)
                    } else if let slot, !hovering {
                        Text("⌃⌥\(slot)").font(.system(size: 8, weight: .semibold, design: .rounded)).opacity(0.7)
                    }
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(flashing ? Color.green : .white.opacity(0.45))
            }
            .padding(8)
            HStack(spacing: 2) {
                if entry.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Color.effectiveAccent)
                }
                if hovering {
                    if entry.isImage {
                        Button { Task { await ClipboardHistory.shared.copyText(from: entry) } } label: { Image(systemName: "text.viewfinder").font(.system(size: 13)) }
                            .buttonStyle(.plain)
                            .help("Copy text from image")
                    }
                    if let url = openableURL {
                        Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.right.circle.fill").font(.system(size: 13)) }
                            .buttonStyle(.plain)
                    }
                    Button { ClipboardHistory.shared.remove(entry) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)) }
                        .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.white.opacity(0.7))
            .padding(4)
        }
        .frame(width: 124, height: 82)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hovering ? 0.16 : 0.1)))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(flashing ? Color.green.opacity(0.8) : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { ClipboardHistory.shared.copy(entry) }
        .onDrag { ClipboardHistory.shared.provider(for: entry) }
        .contextMenu { menu }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    @ViewBuilder private var menu: some View {
        Button(entry.pinned ? "Unpin" : "Pin") { ClipboardHistory.shared.togglePin(entry) }
        if entry.isImage {
            Button("Copy text from image") { Task { await ClipboardHistory.shared.copyText(from: entry) } }
        }
        if let text = entry.text {
            let transforms = ClipTransform.available(for: entry.smartType).filter { $0.apply(to: text) != nil }
            if !transforms.isEmpty {
                Divider()
                ForEach(transforms) { transform in
                    Button(transform.title) { ClipboardHistory.shared.apply(transform, to: entry) }
                }
            }
        }
        if !actions.isEmpty {
            Divider()
            ForEach(actions) { action in
                Button { ClipActions.run(action) } label: { Label(action.title, systemImage: action.symbol) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { ClipboardHistory.shared.remove(entry) }
    }

    /// Call, Maps, Track, Add to Calendar... for what was copied, when the feature is on.
    private var actions: [ClipAction] {
        guard FeatureFlag.actionChips.isEnabled, let text = entry.text else { return [] }
        return ClipActions.detect(text)
    }

    private var openableURL: URL? {
        guard let text = entry.text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        switch entry.smartType {
        case .url: return ClipSmartText.url(from: text)
        case .email: return URL(string: "mailto:\(text)")
        default: return nil
        }
    }

    private var icon: String {
        switch entry.kind {
        case .text: entry.smartType.symbol
        case .image: "photo"
        case .files: "doc"
        }
    }

    @ViewBuilder private var preview: some View {
        if case .files(let urls) = entry.kind {
            // Documents (PDFs and the like) show their name and file icon, never their contents.
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: urls[0].path)).resizable().frame(width: 30, height: 30)
                Text(entry.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
            }
        } else if let img = entry.image {
            Image(nsImage: img).resizable().scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else if entry.smartType == .color, let color = ClipSmartText.color(from: entry.title) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: color)).frame(width: 30, height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.white.opacity(0.3), lineWidth: 1))
                Text(entry.title).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white).lineLimit(2)
            }
        } else if entry.smartType == .url, let url = ClipSmartText.url(from: entry.title) {
            VStack(alignment: .leading, spacing: 2) {
                Text(url.host ?? entry.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(entry.title).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(2).truncationMode(.middle)
            }
        } else if entry.smartType == .code || entry.smartType == .json {
            Text(entry.title)
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.9))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        } else {
            Text(entry.title)
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.92))
                .lineLimit(3)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
        }
    }
}
