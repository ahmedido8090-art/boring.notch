//
//  TaskManager.swift
//  boringNotch
//
//  Daily plan & review. At a chosen time of day the notch drops a note asking
//  what you want to get done; at a second time it drops another one so you
//  can check off what happened and decide what to do with the rest
//  ("send to tomorrow" or "delete").
//
//  A drop is never lost because the Mac was asleep or locked: the scheduler
//  re-checks on launch, on wake and on unlock, and anything that came due in
//  the meantime drops right then. If both the plan and the review were
//  missed, only the most relevant (latest) one drops.
//

import AppKit
import Combine
import Defaults
import EventKit
import SwiftUI

struct DailyTask: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var done = false
    /// The day the task is planned for, "yyyy-MM-dd" in the user's calendar.
    var day: String
    var createdAt = Date()
    var completedAt: Date?
    /// EKReminder identifier when Reminders sync is on.
    var reminderID: String?
}

/// What the Tasks tab is currently asking the user to do.
enum TasksMode: Equatable {
    case list
    case plan
    case review
}

@MainActor
final class TaskManager: ObservableObject {
    static let shared = TaskManager()

    @Published private(set) var tasks: [DailyTask] = []
    @Published var mode: TasksMode = .list
    /// A drop fired but the user has not opened it yet (swiped away, or the
    /// notch was open). The tab shows it until it is acted on.
    @Published private(set) var pendingPrompt: TasksMode?
    @Published private(set) var reminderSyncStatus: String = ""
    /// Tasks finished per day ("yyyy-MM-dd" -> count). Outlives the tasks themselves.
    @Published private(set) var doneByDay: [String: Int] = [:]
    private var lastFiredAt = Date.distantPast
    private var repeatCount = 0

    private let sync = ReminderSync()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var screenLocked = false
    private var saveTask: Task<Void, Never>?
    private var started = false

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(for date: Date) -> String { dayFormatter.string(from: date) }
    static func date(forKey key: String) -> Date? { dayFormatter.date(from: key) }

    var todayKey: String { Self.key(for: Date()) }
    var tomorrowKey: String {
        Self.key(for: Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date())
    }

    // MARK: Queries

    var todayTasks: [DailyTask] { tasks.filter { $0.day == todayKey }.sorted { $0.createdAt < $1.createdAt } }
    /// Not finished and planned for a day that has passed.
    var carriedOver: [DailyTask] {
        tasks.filter { !$0.done && $0.day < todayKey }.sorted { $0.createdAt < $1.createdAt }
    }
    var tomorrowTasks: [DailyTask] { tasks.filter { $0.day == tomorrowKey }.sorted { $0.createdAt < $1.createdAt } }
    var doneCount: Int { todayTasks.filter(\.done).count }
    var openToday: [DailyTask] { todayTasks.filter { !$0.done } }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        load()

        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleCheck(after: 4) }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleCheck(after: 4) }
        })
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screenLocked = true }
        })
        observers.append(dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.screenLocked = false
                // The desktop needs a moment before the notch window is back.
                self?.scheduleCheck(after: 2.5)
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send(); self?.scheduleCheck(after: 1) }
        })

        #if DEBUG
        for (name, action) in [
            ("plan", { TaskManager.shared.fire(.plan) }),
            ("review", { TaskManager.shared.fire(.review) }),
            ("open", { TaskManager.shared.openPrompt() }),
            ("download", { DownloadWatcher.shared.runDemo() }),
            ("toast", { CustomBannerActions.previewTrackToast() }),
            ("quickadd", { QuickAddController.shared.toggle() }),
            ("celebrate", { NotificationCenter.default.post(name: .buddyCelebrate, object: nil) }),
        ] as [(String, () -> Void)] {
            observers.append(dnc.addObserver(forName: .init("com.boringNotch.debug.\(name)"), object: nil, queue: .main) { _ in
                Task { @MainActor in action() }
            })
        }
        #endif

        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer?.tolerance = 5

        if Defaults[.tasksReminderSync] {
            Task { await enableReminderSync() }
        }
        // First pass shortly after launch (login): the notch window and the
        // desktop are still coming up.
        scheduleCheck(after: 6)
    }

    private var checkTask: Task<Void, Never>?
    private func scheduleCheck(after delay: TimeInterval) {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    // MARK: Scheduling

    private func moment(minutes: Int, on date: Date = Date()) -> Date {
        let cal = Calendar.current
        return cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date) ?? date
    }

    /// Fires whichever drop is due. Safe to call as often as you like.
    func check() {
        guard Defaults[.tasksEnabled], !BoringViewCoordinator.shared.firstLaunch, !screenLocked, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        let now = Date()
        let today = todayKey
        let planDue = Defaults[.tasksPlanEnabled]
            && now >= moment(minutes: Defaults[.tasksPlanMinutes])
            && Defaults[.tasksLastPlanDay] != today
        let reviewDue = Defaults[.tasksReviewEnabled]
            && now >= moment(minutes: Defaults[.tasksReviewMinutes])
            && Defaults[.tasksLastReviewDay] != today

        // A drop nobody opened comes back later ("remind me again").
        if let pending = pendingPrompt, Defaults[.tasksRepeatReminder], repeatCount < 3,
           now.timeIntervalSince(lastFiredAt) >= Double(Defaults[.tasksRepeatMinutes]) * 60,
           !planDue, !reviewDue {
            repeatCount += 1
            fire(pending, isRepeat: true)
            return
        }

        if reviewDue {
            // Both missed? The review is the one that matters now.
            if planDue { Defaults[.tasksLastPlanDay] = today }
            Defaults[.tasksLastReviewDay] = today
            // Nothing planned and nothing carried: a review would be empty.
            guard !todayTasks.isEmpty else { return }
            fire(.review)
        } else if planDue {
            Defaults[.tasksLastPlanDay] = today
            fire(.plan)
        }
    }

    /// Debug / "Preview" button in Settings.
    func fire(_ kind: TasksMode, isRepeat: Bool = false) {
        guard kind != .list else { return }
        if !isRepeat { repeatCount = 0 }
        lastFiredAt = Date()
        pendingPrompt = kind
        let banner: CustomBanner
        switch kind {
        case .plan:
            let carried = carriedOver.count
            banner = CustomBanner(
                kind: .tasksPlan,
                title: String(localized: "Plan your day"),
                subtitle: carried > 0
                    ? String(localized: "\(carried) unfinished from before · tap to write today's tasks")
                    : String(localized: "Tap to write today's tasks"),
                symbol: "sun.max.fill"
            )
        case .review:
            let open = openToday.count + carriedOver.count
            banner = CustomBanner(
                kind: .tasksReview,
                title: String(localized: "How did today go?"),
                subtitle: open > 0
                    ? String(localized: "\(doneCount) done · \(open) left to sort out")
                    : String(localized: "\(doneCount) done · everything finished"),
                symbol: "moon.stars.fill"
            )
        case .list:
            return
        }
        var drop = NotchBanner(
            id: "tasks-\(kind == .plan ? "plan" : "review")-\(todayKey)-\(repeatCount)",
            content: .custom(banner),
            priority: .high,
            duration: 16,
            requeueIfPreempted: true
        )
        drop.silent = false
        NotchBannerCenter.shared.submit(drop)
    }

    /// Called when the user taps the drop (or the pending strip in the tab).
    func openPrompt() {
        let kind = pendingPrompt ?? .list
        mode = kind
        pendingPrompt = nil
        if kind == .plan {
            // Write the day's tasks right under the notch, no need to open it.
            QuickAddController.shared.show()
        } else {
            NotchControl.open(tab: .tasks)
        }
    }

    /// "Remind me later": keep the prompt pending and push the next drop out.
    func snoozePrompt() {
        guard pendingPrompt != nil else { return }
        lastFiredAt = Date()
        repeatCount = 0
    }

    func finishPrompt() {
        mode = .list
        pendingPrompt = nil
    }

    // MARK: Editing

    @discardableResult
    func add(_ title: String, day: String? = nil) -> DailyTask? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let task = DailyTask(title: trimmed, day: day ?? todayKey)
        tasks.append(task)
        persist()
        pushToReminders(task.id)
        return task
    }

    func toggle(_ id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].done.toggle()
        tasks[i].completedAt = tasks[i].done ? Date() : nil
        let key = Self.key(for: tasks[i].completedAt ?? Date())
        if tasks[i].done {
            doneByDay[key, default: 0] += 1
        } else if let n = doneByDay[Self.key(for: Date())], n > 0 {
            doneByDay[Self.key(for: Date())] = n - 1
        }
        persist()
        pushToReminders(id)
        if tasks[i].done, !todayTasks.isEmpty, openToday.isEmpty, carriedOver.isEmpty {
            celebrate()
        }
    }

    // MARK: Stats

    /// Done counts for the last 7 days, oldest first.
    var lastWeek: [(key: String, date: Date, done: Int)] {
        (0..<7).reversed().compactMap { offset in
            guard let d = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
            let k = Self.key(for: d)
            return (k, d, doneByDay[k] ?? 0)
        }
    }

    var weekTotal: Int { lastWeek.reduce(0) { $0 + $1.done } }

    /// Consecutive days with at least one finished task, counting back from
    /// today (or yesterday, if today has none yet).
    var streak: Int {
        var day = Date()
        if (doneByDay[Self.key(for: day)] ?? 0) == 0 {
            day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        }
        var count = 0
        while (doneByDay[Self.key(for: day)] ?? 0) > 0 {
            count += 1
            guard let prev = Calendar.current.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return count
    }

    /// Everything planned for today is done: the buddy cheers, a toast drops.
    private func celebrate() {
        NotificationCenter.default.post(name: .buddyCelebrate, object: nil)
        guard NotchControl.currentViewModel()?.notchState != .open else { return }
        let n = todayTasks.count
        let streakText = streak > 1 ? String(localized: " · \(streak)-day streak") : ""
        let banner = CustomBanner(
            kind: .tasksDone,
            title: String(localized: "All done for today"),
            subtitle: String(localized: "\(n) tasks finished") + streakText,
            symbol: "party.popper.fill"
        )
        var drop = NotchBanner(id: "tasks-done-\(todayKey)", content: .custom(banner), priority: .normal, duration: 5, requeueIfPreempted: false)
        drop.silent = false
        NotchBannerCenter.shared.submit(drop)
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = tasks.firstIndex(where: { $0.id == id }), !trimmed.isEmpty else { return }
        tasks[i].title = trimmed
        persist()
        pushToReminders(id)
    }

    func delete(_ id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let removed = tasks.remove(at: i)
        persist()
        if let rid = removed.reminderID { Task { await sync.delete(reminderID: rid) } }
    }

    func move(_ id: UUID, toDay day: String) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].day = day
        persist()
        pushToReminders(id)
    }

    func sendToTomorrow(_ id: UUID) { move(id, toDay: tomorrowKey) }
    func moveToToday(_ id: UUID) { move(id, toDay: todayKey) }

    func sendAllOpenToTomorrow() {
        for t in openToday + carriedOver { sendToTomorrow(t.id) }
    }

    func deleteAllOpen() {
        for t in openToday + carriedOver { delete(t.id) }
    }

    func moveAllCarriedToToday() {
        for t in carriedOver { moveToToday(t.id) }
    }

    // MARK: Persistence

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("boringNotch", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("daily-tasks.json")
    }

    private struct Store: Codable {
        var tasks: [DailyTask]
        var doneByDay: [String: Int]
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL) else { return }
        if let store = try? JSONDecoder().decode(Store.self, from: data) {
            tasks = store.tasks
            doneByDay = store.doneByDay
        } else if let old = try? JSONDecoder().decode([DailyTask].self, from: data) {
            tasks = old
            // Rebuild what we can of the history from finished tasks.
            for t in old where t.done { doneByDay[Self.key(for: t.completedAt ?? Date()), default: 0] += 1 }
        } else { return }
        let keepFrom = Self.key(for: Calendar.current.date(byAdding: .day, value: -120, to: Date()) ?? Date())
        doneByDay = doneByDay.filter { $0.key >= keepFrom }
        // Finished tasks older than a week are just noise.
        let cutoff = Self.key(for: Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date())
        let kept = tasks.filter { !($0.done && $0.day < cutoff) }
        if kept.count != tasks.count { tasks = kept; persist() }
    }

    private func persist() {
        saveTask?.cancel()
        saveTask = Task { [tasks, doneByDay] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if let data = try? JSONEncoder().encode(Store(tasks: tasks, doneByDay: doneByDay)) {
                try? data.write(to: Self.fileURL, options: .atomic)
            }
        }
    }

    // MARK: Reminders

    func enableReminderSync() async {
        let ok = await sync.requestAccess()
        guard ok else {
            reminderSyncStatus = String(localized: "Reminders access was not granted.")
            Defaults[.tasksReminderSync] = false
            return
        }
        reminderSyncStatus = String(localized: "Syncing with the “Boring Notch” list in Reminders.")
        sync.onExternalChange = { [weak self] in
            Task { @MainActor in await self?.pullFromReminders() }
        }
        for t in tasks where t.reminderID == nil { pushToReminders(t.id) }
        await pullFromReminders()
    }

    func disableReminderSync() {
        sync.onExternalChange = nil
        reminderSyncStatus = ""
    }

    private func pushToReminders(_ id: UUID) {
        guard Defaults[.tasksReminderSync], let task = tasks.first(where: { $0.id == id }) else { return }
        Task {
            if let rid = await sync.upsert(task: task),
               let i = tasks.firstIndex(where: { $0.id == id }), tasks[i].reminderID != rid {
                tasks[i].reminderID = rid
                persist()
            }
        }
    }

    /// Reminders → notch: completion changes, new reminders in the list, and
    /// reminders deleted over there.
    func pullFromReminders() async {
        guard Defaults[.tasksReminderSync] else { return }
        guard let remote = await sync.fetchAll() else { return }
        var changed = false
        let byID = Dictionary(uniqueKeysWithValues: remote.map { ($0.id, $0) })

        for i in tasks.indices {
            guard let rid = tasks[i].reminderID else { continue }
            if let r = byID[rid] {
                if r.done != tasks[i].done {
                    tasks[i].done = r.done
                    tasks[i].completedAt = r.done ? Date() : nil
                    changed = true
                }
                if r.title != tasks[i].title, !r.title.isEmpty { tasks[i].title = r.title; changed = true }
            }
        }
        // Deleted in Reminders.
        let before = tasks.count
        tasks.removeAll { t in
            if let rid = t.reminderID { return byID[rid] == nil }
            return false
        }
        if tasks.count != before { changed = true }
        // Added in Reminders.
        let known = Set(tasks.compactMap(\.reminderID))
        for r in remote where !known.contains(r.id) && !r.title.isEmpty {
            var t = DailyTask(title: r.title, day: r.dayKey ?? todayKey)
            t.done = r.done
            t.reminderID = r.id
            tasks.append(t)
            changed = true
        }
        if changed { persist() }
    }
}

// MARK: - Reminders bridge

struct RemoteTask {
    let id: String
    let title: String
    let done: Bool
    let dayKey: String?
}

/// Mirrors the tasks into one Reminders list. Own EKEventStore so nothing
/// else in the app is affected.
@MainActor
final class ReminderSync {
    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var debounce: Task<Void, Never>?
    private let listTitle = "Boring Notch"
    private var ignoreChangesUntil = Date.distantPast

    var onExternalChange: (() -> Void)? {
        didSet {
            if onExternalChange != nil, observer == nil {
                observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.storeChanged() }
                }
            } else if onExternalChange == nil, let o = observer {
                NotificationCenter.default.removeObserver(o)
                observer = nil
            }
        }
    }

    private func storeChanged() {
        // Our own writes echo back as changes.
        guard Date() > ignoreChangesUntil else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.onExternalChange?()
        }
    }

    func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToReminders()) ?? false
    }

    private func calendar() -> EKCalendar? {
        if let existing = store.calendars(for: .reminder).first(where: { $0.title == listTitle }) {
            return existing
        }
        let cal = EKCalendar(for: .reminder, eventStore: store)
        cal.title = listTitle
        cal.source = store.defaultCalendarForNewReminders()?.source
            ?? store.sources.first(where: { $0.sourceType == .local })
            ?? store.sources.first
        guard cal.source != nil else { return nil }
        do {
            try store.saveCalendar(cal, commit: true)
            return cal
        } catch {
            return nil
        }
    }

    func upsert(task: DailyTask) async -> String? {
        guard let cal = calendar() else { return nil }
        let reminder: EKReminder
        if let rid = task.reminderID, let existing = store.calendarItem(withIdentifier: rid) as? EKReminder {
            reminder = existing
        } else {
            reminder = EKReminder(eventStore: store)
            reminder.calendar = cal
        }
        reminder.title = task.title
        reminder.isCompleted = task.done
        if let date = TaskManager.date(forKey: task.day) {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: date)
        }
        ignoreChangesUntil = Date().addingTimeInterval(3)
        do {
            try store.save(reminder, commit: true)
            return reminder.calendarItemIdentifier
        } catch {
            return nil
        }
    }

    func delete(reminderID: String) async {
        guard let reminder = store.calendarItem(withIdentifier: reminderID) as? EKReminder else { return }
        ignoreChangesUntil = Date().addingTimeInterval(3)
        try? store.remove(reminder, commit: true)
    }

    func fetchAll() async -> [RemoteTask]? {
        guard let cal = calendar() else { return nil }
        let predicate = store.predicateForReminders(in: [cal])
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let mapped: [RemoteTask]? = reminders?.map { r in
                    var key: String?
                    if let comps = r.dueDateComponents, let date = Calendar.current.date(from: comps) {
                        key = TaskManager.key(for: date)
                    }
                    return RemoteTask(id: r.calendarItemIdentifier, title: r.title ?? "", done: r.isCompleted, dayKey: key)
                }
                continuation.resume(returning: mapped)
            }
        }
    }
}
