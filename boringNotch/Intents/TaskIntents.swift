//
//  TaskIntents.swift
//  boringNotch
//
//  Spotlight, Siri and Shortcuts access to the daily task list: add a task,
//  complete one, ask what is left. They run inside the app, on the same
//  TaskManager the notch shows, so a task added from Spotlight appears in the
//  Tasks tab immediately (and syncs to Reminders if that is on).
//

import AppIntents
import Foundation

struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task")
    static let defaultQuery = TaskEntityQuery()

    let id: UUID
    @Property(title: "Title") var title: String
    @Property(title: "Done") var done: Bool

    init(_ task: DailyTask) {
        id = task.id
        title = task.title
        done = task.done
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: done ? "Done" : "Open")
    }
}

struct TaskEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [TaskEntity] {
        TaskManager.shared.tasks.filter { identifiers.contains($0.id) }.map(TaskEntity.init)
    }

    /// What the picker offers: everything still open, today's first.
    @MainActor
    func suggestedEntities() async throws -> [TaskEntity] {
        let manager = TaskManager.shared
        return (manager.openToday + manager.carriedOver).map(TaskEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [TaskEntity] {
        TaskManager.shared.tasks
            .filter { !$0.done && $0.title.localizedCaseInsensitiveContains(string) }
            .map(TaskEntity.init)
    }
}

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a task to your daily list in the notch.")

    @Parameter(title: "Task", requestValueDialog: "What do you need to do?")
    var taskTitle: String

    @Parameter(title: "For tomorrow", default: false)
    var forTomorrow: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$taskTitle)") {
            \.$forTomorrow
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<TaskEntity> {
        let manager = TaskManager.shared
        guard let task = manager.add(taskTitle, day: forTomorrow ? manager.tomorrowKey : nil) else {
            throw $taskTitle.needsValueError("What do you need to do?")
        }
        let when = forTomorrow ? String(localized: "tomorrow") : String(localized: "today")
        return .result(value: TaskEntity(task), dialog: "Added “\(task.title)” for \(when).")
    }
}

struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let description = IntentDescription("Marks a task on your daily list as done.")

    @Parameter(title: "Task", requestValueDialog: "Which task did you finish?")
    var task: TaskEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Complete \(\.$task)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let manager = TaskManager.shared
        guard let current = manager.tasks.first(where: { $0.id == task.id }) else {
            return .result(dialog: "That task is no longer on your list.")
        }
        if !current.done { manager.toggle(current.id) }
        return .result(dialog: "Done: “\(current.title)”.")
    }
}

struct OpenTasksLeftIntent: AppIntent {
    static let title: LocalizedStringResource = "Tasks Left Today"
    static let description = IntentDescription("Tells you how many tasks are still open today.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let manager = TaskManager.shared
        let open = manager.openToday.count + manager.carriedOver.count
        let dialog: IntentDialog = open == 0
            ? "Nothing left. Nice work."
            : "\(open) task\(open == 1 ? "" : "s") still open."
        return .result(value: open, dialog: dialog)
    }
}

struct BoringNotchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: ["Add a task in \(.applicationName)", "New \(.applicationName) task"],
            shortTitle: "Add Task", systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: CompleteTaskIntent(),
            phrases: ["Complete a task in \(.applicationName)", "Finish a \(.applicationName) task"],
            shortTitle: "Complete Task", systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: OpenTasksLeftIntent(),
            phrases: ["What's left in \(.applicationName)", "Tasks left in \(.applicationName)"],
            shortTitle: "Tasks Left", systemImageName: "list.bullet"
        )
    }
}
