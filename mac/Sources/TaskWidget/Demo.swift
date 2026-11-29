// `--demo`: the panel with made-up tasks, for trying it out and for screenshots.
// Nothing real is touched: no Keychain, no network, no cache or queue files, no notifications,
// and window position / state go to a separate preferences domain.
import Foundation

/// Where window position and state are saved. The demo keeps its own, so it never moves the real panel.
let prefs: UserDefaults = Demo.on ? UserDefaults(suiteName: "task-widget-demo")! : .standard

enum Demo {
    static let on = CommandLine.arguments.contains("--demo")

    private static func iso(minutesAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-minutesAgo * 60))
    }

    private static func day(_ offset: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Clock.zone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date().addingTimeInterval(TimeInterval(offset * 86_400)))
    }

    private static func task(_ id: Int, _ title: String, _ q: Quadrant, project: Int? = nil, due: String? = nil,
                             time: String? = nil, today: Bool = true, done: Bool = false, question: String? = nil,
                             overdue: Bool = false, agent: Bool = false, focus: Int = 0, trashed: Bool = false) -> TaskItem {
        TaskItem(id: id, title: title, notes: nil, projectId: project, urgent: q.flags.urgent, important: q.flags.important,
                 quadrant: q.rawValue, dueDate: due, dueTime: time, todayDate: today ? day(0) : nil, todaySort: nil,
                 status: done ? "done" : "open", completedAt: done ? iso(minutesAgo: 90) : nil, question: question,
                 answer: nil, needsAnswer: question != nil, overdue: overdue, dueToday: due == day(0), dueSoon: false,
                 byAgent: agent, focusSeconds: focus, inTrash: trashed, deletedAt: trashed ? iso(minutesAgo: 300) : nil)
    }

    static let todayTasks: [TaskItem] = [
        task(1, "Send meeting agenda", .urgentImportant, project: 1, due: day(-1), overdue: true),
        task(2, "Reply supplier about MOQ", .urgentImportant, project: 1, due: day(0), time: "17:00", focus: 1500),
        task(3, "Write the product spec", .important, project: 2, agent: true),
        task(4, "Book flight", .important, question: "Which date do you fly?", agent: true),
        task(5, "Renew car insurance", .urgent, project: 3, due: day(2)),
        task(6, "Read chapter 4", .later),
    ]

    static let laterTasks: [TaskItem] = [
        task(7, "Plan the launch email", .important, project: 2, today: false, agent: true),
        task(8, "Fix the kitchen tap", .urgent, project: 3, today: false),
        task(9, "Sort old photos", .later, project: 3, today: false),
    ]

    static let doneTasks: [TaskItem] = [
        task(10, "Morning review", .important, done: true, agent: true),
        task(11, "Pay electricity bill", .urgent, project: 3, done: true),
    ]

    static var today: TodayResponse {
        TodayResponse(date: day(0),
                      counts: Counts(total: 8, done: 2, open: 6, overdue: 1, needsAnswer: 1),
                      currentTaskId: 2,
                      focus: FocusSession(id: 1, taskId: 2, startedAt: iso(minutesAgo: 0.8)),
                      tasks: todayTasks, done: doneTasks)
    }

    static let projects: [Project] = [
        Project(id: 1, parentId: nil, name: "Work", color: nil, icon: nil, sort: 0, archived: false, openCount: 2),
        Project(id: 2, parentId: 1, name: "Launch", color: nil, icon: nil, sort: 0, archived: false, openCount: 2),
        Project(id: 3, parentId: nil, name: "Home", color: nil, icon: nil, sort: 1, archived: false, openCount: 3),
    ]

    static var activity: [Activity] {
        [
            Activity(id: 5, at: iso(minutesAgo: 4), actor: "agent", action: "update", taskId: 2, projectId: nil,
                     title: "Reply supplier about MOQ",
                     changes: ["due_time": Change(from: .null, to: .string("17:00"))], undoneAt: nil, undoable: true),
            Activity(id: 4, at: iso(minutesAgo: 35), actor: "agent", action: "create", taskId: 4, projectId: nil,
                     title: "Book flight", changes: [:], undoneAt: nil, undoable: true),
            Activity(id: 3, at: iso(minutesAgo: 90), actor: "owner", action: "complete", taskId: 11, projectId: nil,
                     title: "Pay electricity bill", changes: [:], undoneAt: nil, undoable: true),
            Activity(id: 2, at: iso(minutesAgo: 180), actor: "agent", action: "delete", taskId: 12, projectId: nil,
                     title: "Call the bank", changes: [:], undoneAt: nil, undoable: true),
            Activity(id: 1, at: iso(minutesAgo: 240), actor: "agent", action: "plan_today", taskId: nil, projectId: nil,
                     title: "6 tasks", changes: [:], undoneAt: iso(minutesAgo: 230), undoable: false),
        ]
    }

    static let trash: [TaskItem] = [
        task(12, "Call the bank", .urgent, today: false, agent: true, trashed: true),
        task(13, "Old idea: weekly newsletter", .later, today: false, trashed: true),
    ]
}
