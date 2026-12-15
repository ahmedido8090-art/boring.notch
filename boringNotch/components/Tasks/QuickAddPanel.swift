//
//  QuickAddPanel.swift
//  boringNotch
//
//  A small black pill that appears right under the notch so you can type
//  tasks without opening the notch: from the plan drop, or from the global
//  quick-add shortcut. Return adds a task and keeps the field ready for the
//  next; Esc (or clicking elsewhere) closes it.
//

import AppKit
import Combine
import Defaults
import SwiftUI

private final class QuickAddWindow: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class QuickAddController: ObservableObject {
    static let shared = QuickAddController()

    @Published private(set) var added: [String] = []
    private var window: QuickAddWindow?
    private var resignObserver: NSObjectProtocol?
    private var cancellable: AnyCancellable?

    static let width: CGFloat = 390

    var isVisible: Bool { window?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        guard Defaults[.tasksEnabled] else { return }
        guard let (screen, notchHeight) = target() else { return }
        added = []
        let window = self.window ?? makeWindow()
        self.window = window
        window.contentView = NSHostingView(rootView: QuickAddView(controller: self))
        position(window, on: screen, notchHeight: notchHeight)
        // The drop that led here is done with.
        if NotchBannerCenter.shared.active?.custom != nil { NotchBannerCenter.shared.dismissActive() }
        window.alphaValue = 1
        window.makeKeyAndOrderFront(nil)
        cancellable = $added.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resize() }
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // Clicking the pill's own buttons can bounce key status.
                try? await Task.sleep(for: .milliseconds(150))
                if self?.window?.isKeyWindow == false { self?.hide() }
            }
        }
    }

    func hide() {
        if let o = resignObserver { NotificationCenter.default.removeObserver(o) }
        resignObserver = nil
        cancellable = nil
        window?.orderOut(nil)
        window?.contentView = nil
    }

    func openFullList() {
        hide()
        TaskManager.shared.mode = .plan
        NotchControl.open(tab: .tasks)
    }

    func add(_ text: String) {
        if TaskManager.shared.add(text) != nil {
            added.insert(text.trimmingCharacters(in: .whitespacesAndNewlines), at: 0)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    // MARK: Window

    private func target() -> (NSScreen, CGFloat)? {
        guard let vm = NotchControl.currentViewModel() else { return nil }
        let screen = vm.screenUUID.flatMap { NSScreen.screen(withUUID: $0) } ?? NSScreen.main
        guard let screen else { return nil }
        return (screen, max(screen.frame.maxY - screen.visibleFrame.maxY, vm.effectiveClosedNotchHeight))
    }

    private var contentHeight: CGFloat {
        64 + CGFloat(min(added.count, 4)) * 27 + (added.isEmpty ? 0 : 8)
    }

    private func position(_ window: NSPanel, on screen: NSScreen, notchHeight: CGFloat) {
        let h = contentHeight + 20
        let frame = CGRect(
            x: screen.frame.midX - Self.width / 2,
            y: screen.frame.maxY - notchHeight - 6 - h,
            width: Self.width, height: h
        )
        window.setFrame(frame, display: true)
    }

    private func resize() {
        guard let window, window.isVisible, let (screen, notchHeight) = target() else { return }
        position(window, on: screen, notchHeight: notchHeight)
    }

    private func makeWindow() -> QuickAddWindow {
        let w = QuickAddWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .mainMenu + 5
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.onCancel = { [weak self] in self?.hide() }
        return w
    }
}

struct QuickAddView: View {
    @ObservedObject var controller: QuickAddController
    @ObservedObject private var tasks = TaskManager.shared
    @State private var text = ""
    @State private var appeared = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Color.orange.opacity(0.18))
                        Image(systemName: "sun.max.fill").font(.system(size: 15)).foregroundStyle(.orange)
                    }
                    .frame(width: 32, height: 32)

                    TextField("What do you want to get done?", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .focused($focused)
                        .onSubmit(submit)

                    if !text.isEmpty {
                        Text("↩").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                    }
                    Text("\(tasks.todayTasks.count)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.14)))
                        .foregroundStyle(.white.opacity(0.8))
                        .help("Tasks today")
                    Button { controller.openFullList() } label: {
                        Image(systemName: "list.bullet").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help("Open the full list")
                }

                if !controller.added.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(controller.added.prefix(4).enumerated()), id: \.offset) { _, item in
                            HStack(spacing: 7) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12))
                                Text(item).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                                Spacer()
                            }
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .padding(.leading, 42)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.black)
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
            )
            .scaleEffect(appeared ? 1 : 0.7, anchor: .top)
            .opacity(appeared ? 1 : 0)
            Spacer(minLength: 0)
        }
        .padding(10)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: controller.added)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { appeared = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { focused = true }
        }
    }

    private func submit() {
        controller.add(text)
        text = ""
        focused = true
    }
}
