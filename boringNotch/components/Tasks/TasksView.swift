//
//  TasksView.swift
//  boringNotch
//
//  The Tasks tab of the open notch: today's list, an input that keeps focus
//  so you can write as many tasks as you like, and the plan / review
//  workflows the scheduled drops lead into.
//

import AppKit
import Defaults
import SwiftUI

struct TasksView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var manager = TaskManager.shared
    @Default(.tasksReminderSync) private var reminderSync

    @State private var draft = ""
    @State private var editing = false
    @State private var showWeek = false
    @FocusState private var fieldFocused: Bool
    @State private var window: NSWindow?

    private var rows: [DailyTask] { manager.todayTasks }
    private var carried: [DailyTask] { manager.carriedOver }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                header
                if showWeek {
                    WeekView()
                        .transition(.opacity)
                } else {
                    list
                    inputField
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            // Two-finger scrolling the list must not count as the swipe-up
            // that closes the notch.
            .onHover { vm.isHoveringScrollable = $0 }

            sidePanel
                .frame(width: 168)
        }
        .padding(.top, 2)
        .background(BannerWindowReader { window = $0 })
        .onChange(of: fieldFocused) { _, focused in
            if !focused { endEditing() }
        }
        .onDisappear { endEditing(); vm.isHoveringScrollable = false }
        .animation(.smooth(duration: 0.25), value: manager.tasks)
        .animation(.smooth(duration: 0.25), value: manager.mode)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            if !rows.isEmpty {
                Text("\(manager.doneCount)/\(rows.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .foregroundStyle(.white.opacity(0.85))
            }
            Spacer()
            Button { withAnimation(.smooth(duration: 0.25)) { showWeek.toggle() } } label: {
                Image(systemName: showWeek ? "checklist" : "chart.bar.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(6)
                    .background(Circle().fill(.white.opacity(showWeek ? 0.2 : 0.1)))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help(showWeek ? "Back to today" : "This week")
            if reminderSync {
                Label("Reminders", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private var title: String {
        if showWeek { return String(localized: "This week") }
        return switch manager.mode {
        case .plan: String(localized: "Plan your day")
        case .review: String(localized: "How did today go?")
        case .list: String(localized: "Today")
        }
    }

    private var list: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 2) {
                if !carried.isEmpty {
                    sectionLabel(String(localized: "Unfinished from before"))
                    ForEach(carried) { task in
                        TaskRow(task: task, mode: manager.mode, carried: true)
                    }
                    if !rows.isEmpty { sectionLabel(String(localized: "Today")) }
                }
                ForEach(rows) { task in
                    TaskRow(task: task, mode: manager.mode, carried: false)
                }
                if rows.isEmpty && carried.isEmpty {
                    Text(manager.mode == .review
                         ? String(localized: "Nothing was planned today.")
                         : String(localized: "No tasks yet. Add the first one below."))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.4))
            .padding(.top, 3)
    }

    /// A tap target in front of the real field: the notch window can only
    /// take keyboard focus once we ask for it, and a click on a field in a
    /// window that cannot become key would do nothing.
    private var inputField: some View {
        HStack(spacing: 7) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(editing ? Color.effectiveAccent : .white.opacity(0.45))
            TextField(String(localized: "Add a task…"), text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .focused($fieldFocused)
                .allowsHitTesting(editing)
                .onSubmit { submit() }
                .onKeyPress(.escape) {
                    fieldFocused = false
                    return .handled
                }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(editing ? 0.14 : 0.08)))
        .contentShape(Rectangle())
        .onTapGesture { beginEditing() }
    }

    @ViewBuilder
    private var sidePanel: some View {
        // Must fit the 190pt open notch with all three review buttons showing;
        // anything taller spills past the clip and the notch looks square-cornered.
        VStack(spacing: 6) {
            ProgressRing(done: manager.doneCount, total: rows.count)
                .frame(width: 40, height: 40)

            switch manager.mode {
            case .review:
                let open = manager.openToday.count + carried.count
                if open > 0 {
                    panelButton(String(localized: "All to tomorrow"), "arrow.turn.down.right") {
                        manager.sendAllOpenToTomorrow()
                    }
                    panelButton(String(localized: "Delete the rest"), "trash", tint: .red) {
                        manager.deleteAllOpen()
                    }
                }
                panelButton(String(localized: "Done"), "checkmark", prominent: true) { manager.finishPrompt() }
            case .plan:
                if !carried.isEmpty {
                    panelButton(String(localized: "Bring all to today"), "arrow.up.right") {
                        manager.moveAllCarriedToToday()
                    }
                }
                panelButton(String(localized: "Ready"), "checkmark", prominent: true) { manager.finishPrompt() }
            case .list:
                if let pending = manager.pendingPrompt {
                    panelButton(pending == .plan ? String(localized: "Plan the day") : String(localized: "Review the day"),
                                pending == .plan ? "sun.max.fill" : "moon.stars.fill", prominent: true) {
                        manager.openPrompt()
                    }
                    panelButton(String(localized: "Remind me later"), "clock") { manager.snoozePrompt() }
                } else {
                    Text(manager.tomorrowTasks.isEmpty
                         ? String(localized: "Nothing for tomorrow yet")
                         : String(localized: "\(manager.tomorrowTasks.count) planned for tomorrow"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                    if !rows.isEmpty {
                        panelButton(String(localized: "Review now"), "moon.stars") { manager.mode = .review }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func panelButton(_ title: String, _ symbol: String, tint: Color = .white, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .foregroundStyle(prominent ? Color.black : tint.opacity(0.9))
            .background(Capsule().fill(prominent ? Color.white.opacity(0.92) : Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    // MARK: Editing focus

    private func beginEditing() {
        guard !editing else { return }
        editing = true
        vm.isPopoverActive = true
        if let panel = window as? BoringNotchSkyLightWindow {
            panel.wantsKeyForTextInput = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true }
    }

    private func endEditing() {
        guard editing else { return }
        editing = false
        submit(keepFocus: false)
        if let panel = window as? BoringNotchSkyLightWindow {
            panel.wantsKeyForTextInput = false
        }
        vm.isPopoverActive = false
    }

    private func submit(keepFocus: Bool = true) {
        if manager.add(draft) != nil { draft = "" }
        if keepFocus { fieldFocused = true }
    }
}

private struct TaskRow: View {
    @ObservedObject private var manager = TaskManager.shared
    let task: DailyTask
    let mode: TasksMode
    let carried: Bool
    @State private var hovering = false

    private var showsSortActions: Bool { !task.done && (mode == .review || carried) }

    var body: some View {
        HStack(spacing: 8) {
            Button { manager.toggle(task.id) } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(task.done ? Color.green : .white.opacity(0.55))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)

            Text(task.title)
                .font(.system(size: 13))
                .strikethrough(task.done)
                .foregroundStyle(.white.opacity(task.done ? 0.4 : 0.95))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showsSortActions {
                if carried {
                    chip(String(localized: "Today"), "arrow.up.right") { manager.moveToToday(task.id) }
                } else {
                    chip(String(localized: "Tomorrow"), "arrow.turn.down.right") { manager.sendToTomorrow(task.id) }
                }
                chip(nil, "trash", tint: .red) { manager.delete(task.id) }
            } else if hovering {
                chip(nil, "trash", tint: .white.opacity(0.7)) { manager.delete(task.id) }
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 26)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private func chip(_ label: String?, _ symbol: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                if let label { Text(label).font(.system(size: 10, weight: .medium)) }
            }
            .padding(.horizontal, label == nil ? 6 : 8)
            .padding(.vertical, 4)
            .foregroundStyle(tint.opacity(0.9))
            .background(Capsule().fill(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }
}

private struct ProgressRing: View {
    let done: Int
    let total: Int

    private var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 6)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(fraction >= 1 ? Color.green : Color.effectiveAccent,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.5, dampingFraction: 0.75), value: fraction)
            if total == 0 {
                Image(systemName: "checklist").font(.system(size: 18)).foregroundStyle(.white.opacity(0.5))
            } else {
                Text("\(Int(fraction * 100))%")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }
}


/// Done-per-day bars for the last week, plus the streak.
private struct WeekView: View {
    @ObservedObject private var manager = TaskManager.shared

    private static let letter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEEE"; return f
    }()

    var body: some View {
        let week = manager.lastWeek
        let peak = max(week.map(\.done).max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                stat(symbol: "flame.fill", tint: manager.streak > 0 ? .orange : .gray,
                     value: "\(manager.streak)", label: manager.streak == 1 ? String(localized: "day streak") : String(localized: "day streak"))
                stat(symbol: "checkmark.circle.fill", tint: .green, value: "\(manager.weekTotal)", label: String(localized: "done this week"))
                Spacer()
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(week.enumerated()), id: \.offset) { index, day in
                    let isToday = index == week.count - 1
                    VStack(spacing: 3) {
                        Text("\(day.done)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(day.done == 0 ? 0.25 : 0.8))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isToday ? Color.effectiveAccent : Color.white.opacity(day.done == 0 ? 0.1 : 0.4))
                            .frame(height: max(4, CGFloat(day.done) / CGFloat(peak) * 44))
                        Text(Self.letter.string(from: day.date))
                            .font(.system(size: 10, weight: isToday ? .bold : .regular))
                            .foregroundStyle(.white.opacity(isToday ? 0.9 : 0.45))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .animation(.smooth, value: week.map(\.done))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func stat(symbol: String, tint: Color, value: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 14))
            Text(value).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
        }
    }
}
