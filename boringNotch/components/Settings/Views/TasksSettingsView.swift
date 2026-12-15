//
//  TasksSettingsView.swift
//  boringNotch
//

import Defaults
import SwiftUI

/// A time-of-day picker backed by "minutes after midnight".
private struct MinutesPicker: View {
    let title: LocalizedStringKey
    @Binding var minutes: Int

    var body: some View {
        DatePicker(title, selection: Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
        ), displayedComponents: .hourAndMinute)
    }
}

struct TasksSettingsView: View {
    @Default(.tasksEnabled) private var enabled
    @Default(.tasksPlanEnabled) private var planEnabled
    @Default(.tasksReviewEnabled) private var reviewEnabled
    @Default(.tasksPlanMinutes) private var planMinutes
    @Default(.tasksReviewMinutes) private var reviewMinutes
    @Default(.tasksReminderSync) private var reminderSync
    @Default(.tasksRepeatReminder) private var repeatReminder
    @Default(.tasksRepeatMinutes) private var repeatMinutes
    @ObservedObject private var manager = TaskManager.shared

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .tasksEnabled) { Text("Daily tasks") }
                Defaults.Toggle(key: .tasksShowBadge) { Text("Show a dot on the Tasks tab when a plan or review is waiting") }
                    .disabled(!enabled)
            } header: {
                Text("General")
            } footer: {
                HelpText("Write your tasks in the Tasks tab of the open notch. At the times below the notch drops a note; tap it to plan or review.")
            }

            Section {
                Defaults.Toggle(key: .tasksPlanEnabled) { Text("Morning plan") }
                MinutesPicker(title: "Plan time", minutes: $planMinutes).disabled(!planEnabled)
                Defaults.Toggle(key: .tasksReviewEnabled) { Text("Evening review") }
                MinutesPicker(title: "Review time", minutes: $reviewMinutes).disabled(!reviewEnabled)
            } header: {
                Text("When the notch drops a note")
            } footer: {
                HelpText("If your Mac is closed or asleep at that time, the note drops as soon as you unlock it. If both were missed, only the review drops.")
            }
            .disabled(!enabled)

            Section {
                Defaults.Toggle(key: .tasksRepeatReminder) { Text("Remind me again if I don't open it") }
                Picker("Remind again after", selection: $repeatMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                }
                .disabled(!repeatReminder)
            } header: {
                Text("Reminders for the drops")
            } footer: {
                HelpText("A plan or review drop you swipe away comes back (up to three times) until you open it. Tapping the plan drop lets you type tasks right under the notch; the quick-add shortcut does the same any time (set it in Shortcuts).")
            }
            .disabled(!enabled)

            Section {
                Toggle("Sync with Apple Reminders", isOn: $reminderSync)
                    .onChange(of: reminderSync) { _, on in
                        Task { @MainActor in
                            if on { await manager.enableReminderSync() } else { manager.disableReminderSync() }
                        }
                    }
                if !manager.reminderSyncStatus.isEmpty && reminderSync {
                    HelpText(LocalizedStringKey(manager.reminderSyncStatus))
                }
            } header: {
                Text("Reminders")
            } footer: {
                HelpText("Tasks appear in a “Boring Notch” list, so they also show on your iPhone. Completing one on either side updates the other.")
            }
            .disabled(!enabled)

            Section {
                HStack {
                    Button("Preview plan drop") { manager.fire(.plan) }
                    Button("Preview review drop") { manager.fire(.review) }
                }
            } header: {
                Text("Try it")
            }
            .disabled(!enabled)
        }
        .formStyle(.grouped)
        .navigationTitle("Tasks")
    }
}
