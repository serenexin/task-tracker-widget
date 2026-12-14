// App state: cached lists, live sync, the offline write queue and the focus timer.
import Foundation
import SwiftUI

struct PendingWrite: Codable, Identifiable {
    var id = UUID()
    var method: String
    var path: String
    var body: Data?
    var attempts: Int? = 0 // optional so queues saved by older builds still load
}

/// Where the window is: the normal pill / panel, tucked into a thin tab at a screen edge, or closed
/// (gone from the screen; the menu bar icon brings it back). Sync and reminders run in all three.
enum WindowMode: String { case shown, tucked, closed }

enum Tab: String, CaseIterable { case today = "今天", quadrant = "象限", project = "Project" }
enum Overlay { case activity, trash }

struct Cache: Codable {
    var today: TodayResponse?
    var openTasks: [TaskItem]
    var projects: [Project]
}

@MainActor
final class Store: ObservableObject {
    static let focusMinutes = 25
    static let breakMinutes = 5

    @Published var today: TodayResponse? {
        didSet { if let name = today?.timezone, let zone = TimeZone(identifier: name) { Clock.zone = zone } }
    }
    @Published var openTasks: [TaskItem] = []
    @Published var projects: [Project] = []
    @Published var activity: [Activity] = []
    @Published var trash: [TaskItem] = []
    @Published var expanded: Bool { didSet { prefs.set(expanded, forKey: "expanded"); onExpandChange?(expanded) } }
    @Published var tab: Tab = .today
    @Published var overlay: Overlay?
    @Published var editingId: Int?
    @Published var online = true
    @Published var message: String?
    @Published var pending: [PendingWrite] = []
    @Published var now = Date()
    @Published var breakUntil: Date?
    /// The task whose 25 minutes just ended: the pill asks "做完了吗?" until she picks done / +25 / rest.
    @Published var askDone: TaskItem?
    @Published var hasKey = Demo.on || Keychain.read() != nil

    @Published var windowMode: WindowMode {
        didSet { prefs.set(windowMode.rawValue, forKey: "windowMode"); onModeChange?(windowMode) }
    }
    var onExpandChange: ((Bool) -> Void)?
    var onModeChange: ((WindowMode) -> Void)?
    let api = APIClient()
    let notifier = Notifier()
    private var rev = -1
    private var lastFull = Date.distantPast
    private var flushing = false
    private var stoppingFocus = false
    private var nextTempId = -1

    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Task Widget", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() {
        expanded = prefs.bool(forKey: "expanded")
        windowMode = WindowMode(rawValue: prefs.string(forKey: "windowMode") ?? "") ?? .shown
        if Demo.on {
            today = Demo.today
            openTasks = Demo.todayTasks + Demo.laterTasks
            projects = Demo.projects
        } else {
            loadCache()
        }
    }

    // MARK: derived

    /// The one task the pill shows: the timed one if a timer runs (picked from any list), else the top of today.
    var currentTask: TaskItem? {
        if let f = today?.focus,
           let t = today?.tasks.first(where: { $0.id == f.taskId }) ?? openTasks.first(where: { $0.id == f.taskId }) { return t }
        return today?.tasks.first
    }

    func isTiming(_ t: TaskItem) -> Bool { today?.focus?.taskId == t.id && focusRemaining != nil }

    /// "Do this now" from any row: start its 25 minutes and fold back to the pill, which then shows it.
    func doNow(_ t: TaskItem) {
        editingId = nil
        startFocus(t) { [weak self] in self?.expanded = false }
    }

    var hasOverdue: Bool { (today?.tasks ?? []).contains { $0.overdue } }

    var focusRemaining: Int? {
        guard let f = today?.focus, let start = JSON.parseDate(f.startedAt) else { return nil }
        return max(0, Store.focusMinutes * 60 - Int(now.timeIntervalSince(start)))
    }

    var breakRemaining: Int? {
        guard let b = breakUntil else { return nil }
        let s = Int(b.timeIntervalSince(now))
        return s > 0 ? s : nil
    }

    func project(_ id: Int?) -> Project? { projects.first { $0.id == id } }

    // MARK: loop

    func start() {
        if !Demo.on { // the demo only runs the clock: no reminders, no sync
            notifier.requestPermission()
            Task { await self.loop() }
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickClock() }
        }
    }

    /// Polls every 3 seconds while she is at the Mac. After 10 minutes without keyboard or mouse it
    /// stops asking, so the cloud database can sleep (Neon free plan: 100 compute hours a month).
    /// Queued writes still go out; the first touch after a break syncs at once.
    private func loop() async {
        while true {
            if Store.secondsIdle() < Store.idleAfterSeconds || !pending.isEmpty { await syncOnce() }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    static let idleAfterSeconds: Double = 600

    static func secondsIdle() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    func syncOnce() async {
        hasKey = Keychain.read() != nil
        guard hasKey else { return }
        await flush()
        do {
            let s = try await api.get("/sync", as: SyncResponse.self)
            online = true
            let stale = Date().timeIntervalSince(lastFull) > 60 || s.date != today?.date
            if s.rev != rev || stale {
                try await refresh()
                rev = s.rev
            }
        } catch {
            online = false
        }
    }

    func refresh() async throws {
        guard pending.isEmpty else { return } // never overwrite optimistic changes not yet sent
        async let t = api.get("/today", as: TodayResponse.self)
        async let o = api.get("/tasks?status=open&limit=500", as: TaskList.self)
        async let p = api.get("/projects", as: ProjectList.self)
        let (today, open, projects) = try await (t, o, p)
        guard pending.isEmpty else { return }
        self.today = today
        self.openTasks = open.tasks
        self.projects = projects.projects
        lastFull = Date()
        saveCache()
        notifier.reschedule(open.tasks)
        if askDone != nil { if let live = liveAskDone() { askDone = live } else { startBreak() } }
        if overlay == .activity { await loadActivity() }
        if overlay == .trash { await loadTrash() }
    }

    private func tickClock() {
        now = Date()
        if let remaining = focusRemaining, remaining == 0, !stoppingFocus, let f = today?.focus {
            stoppingFocus = true
            let t = currentTask
            if !Demo.on { notifier.focusDone(title: t?.title ?? "") }
            today?.focus = nil
            if let t, t.id == f.taskId {
                askDone = t
                editingId = nil
                expanded = false
                if windowMode != .shown { windowMode = .shown } // the question must be on screen
            } else {
                startBreak()
            }
            enqueue("POST", "/tasks/\(f.taskId)/focus/stop")
            stoppingFocus = false
        }
    }

    // MARK: offline queue

    private func enqueue(_ method: String, _ path: String, _ body: [String: Any]? = nil) {
        guard !Demo.on else { return } // the change stays on screen only; nothing is sent or saved
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        pending.append(PendingWrite(method: method, path: path, body: data))
        saveQueue()
        Task { await self.flushAndRefresh() }
    }

    func flushAndRefresh() async {
        await flush()
        if pending.isEmpty { try? await refresh() }
    }

    /// Sends queued writes in order. Each carries its own id as Idempotency-Key, so a replay
    /// after a dropped connection never creates a second copy.
    private func flush() async {
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }
        while let w = pending.first {
            do {
                _ = try await api.send(w.method, w.path, body: w.body, idempotencyKey: w.id.uuidString)
                online = true
            } catch let e as APIError where e.isPermanent {
                message = "没存进去:\(e.localizedDescription)"
            } catch APIError.http(409, "in_progress", _) {
                // The first copy is still running on the server. Keep the write (the server takes over
                // a claim stuck for 2 minutes); after many tries just tell her it is waiting.
                pending[0].attempts = (pending[0].attempts ?? 0) + 1
                saveQueue()
                if (pending[0].attempts ?? 0) >= 20 { message = "有一个改动还在等伺服器,会自动再试" }
                return
            } catch {
                online = false
                return
            }
            pending.removeFirst()
            saveQueue()
        }
    }

    // MARK: actions (optimistic, then queued)

    func complete(_ t: TaskItem) {
        guard !t.isPendingCreate else { return }
        if today?.focus?.taskId == t.id { today?.focus = nil }
        if var day = today, let i = day.tasks.firstIndex(where: { $0.id == t.id }) {
            var done = day.tasks.remove(at: i)
            done.status = "done"
            day.done.append(done)
            day.counts.done += 1
            day.counts.open -= 1
            today = day
        }
        openTasks.removeAll { $0.id == t.id }
        enqueue("POST", "/tasks/\(t.id)/complete")
    }

    func reopen(_ t: TaskItem) {
        if var day = today, let i = day.done.firstIndex(where: { $0.id == t.id }) {
            var open = day.done.remove(at: i)
            open.status = "open"
            day.tasks.append(open)
            today = day
        }
        enqueue("POST", "/tasks/\(t.id)/reopen")
    }

    /// Today in the API's timezone from the clock, not from the cached list (which may be from yesterday).
    static func localToday() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Clock.zone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    func quickAdd(_ title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let temp = TaskItem(id: nextTempId, title: clean, notes: nil, projectId: nil, urgent: false, important: false,
                            quadrant: "later", dueDate: nil, dueTime: nil, todayDate: Store.localToday(), todaySort: nil,
                            status: "open", completedAt: nil, question: nil, answer: nil, needsAnswer: false,
                            overdue: false, dueToday: false, dueSoon: false, byAgent: false, focusSeconds: 0,
                            inTrash: false, deletedAt: nil)
        nextTempId -= 1
        today?.tasks.append(temp)
        openTasks.append(temp)
        // A real date, not "today": a write replayed after midnight must keep the day it was typed.
        enqueue("POST", "/tasks", ["title": clean, "today_date": Store.localToday()])
    }

    func update(_ t: TaskItem, _ fields: [String: Any]) {
        guard !t.isPendingCreate, !fields.isEmpty else { return }
        enqueue("PATCH", "/tasks/\(t.id)", fields)
    }

    func setQuadrant(_ id: Int, _ q: Quadrant) {
        guard let i = openTasks.firstIndex(where: { $0.id == id }) else { return }
        let f = q.flags
        openTasks[i].urgent = f.urgent
        openTasks[i].important = f.important
        openTasks[i].quadrant = q.rawValue
        enqueue("PATCH", "/tasks/\(id)", ["urgent": f.urgent, "important": f.important])
    }

    func delete(_ t: TaskItem) {
        today?.tasks.removeAll { $0.id == t.id }
        openTasks.removeAll { $0.id == t.id }
        editingId = nil
        enqueue("DELETE", "/tasks/\(t.id)")
    }

    func restore(_ t: TaskItem) {
        trash.removeAll { $0.id == t.id }
        enqueue("POST", "/tasks/\(t.id)/restore")
    }

    func undo(_ a: Activity) {
        if let i = activity.firstIndex(where: { $0.id == a.id }) { activity[i].undoable = false }
        enqueue("POST", "/activity/\(a.id)/undo")
    }

    /// Never queued: the server's clock times the round, so the timer starts only once the server says so.
    func startFocus(_ t: TaskItem, then: (() -> Void)? = nil) {
        guard !t.isPendingCreate else { return }
        if Demo.on {
            breakUntil = nil
            today?.focus = FocusSession(id: 1, taskId: t.id, startedAt: ISO8601DateFormatter().string(from: Date()))
            return
        }
        Task {
            do {
                let data = try await api.send("POST", "/tasks/\(t.id)/focus/start", idempotencyKey: UUID().uuidString)
                struct R: Decodable { var focus: FocusSession }
                let r = try JSON.decoder.decode(R.self, from: data)
                breakUntil = nil
                today?.focus = r.focus
                askDone = nil
                online = true
                then?()
            } catch {
                message = "计时器要连上线才能开始"
            }
        }
    }

    func startBreak() {
        askDone = nil
        breakUntil = Date().addingTimeInterval(TimeInterval(Store.breakMinutes * 60))
    }

    /// Answers to "做完了吗?": done = tick it and rest; extend = another 25 minutes on the same task; rest = keep it open.
    func answerDone() {
        if let t = liveAskDone() { complete(t) }
        startBreak()
    }

    func extendFocus() {
        guard let t = liveAskDone() else { startBreak(); return } // ticked or deleted meanwhile: nothing left to time
        startFocus(t)
    }

    /// The asked-about task as it is now: nil once it was ticked, deleted or trashed (here, by the AI agent, or on another device).
    private func liveAskDone() -> TaskItem? {
        guard let id = askDone?.id else { return nil }
        return (today?.tasks.first { $0.id == id } ?? openTasks.first { $0.id == id }).flatMap { $0.isDone || $0.inTrash ? nil : $0 }
    }

    func stopFocus() {
        guard let f = today?.focus else { return }
        today?.focus = nil
        enqueue("POST", "/tasks/\(f.taskId)/focus/stop")
    }

    func addProject(_ name: String, parent: Int?) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var body: [String: Any] = ["name": clean]
        if let parent { body["parent_id"] = parent }
        enqueue("POST", "/projects", body)
    }

    func renameProject(_ p: Project, _ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        enqueue("PATCH", "/projects/\(p.id)", ["name": clean])
    }

    func archiveProject(_ p: Project) {
        projects.removeAll { $0.id == p.id }
        enqueue("DELETE", "/projects/\(p.id)")
    }

    func loadActivity() async {
        if Demo.on { activity = Demo.activity; return }
        if let a = try? await api.get("/activity?limit=50", as: ActivityList.self) { activity = a.activity }
    }

    func loadTrash() async {
        if Demo.on { trash = Demo.trash; return }
        if let t = try? await api.get("/tasks?status=trash", as: TaskList.self) { trash = t.tasks }
    }

    // MARK: disk

    private func saveCache() {
        let c = Cache(today: today, openTasks: openTasks, projects: projects)
        if let d = try? JSON.encoder.encode(c) { try? d.write(to: dir.appendingPathComponent("cache.json"), options: .atomic) }
    }

    private func saveQueue() {
        if let d = try? JSON.encoder.encode(pending) { try? d.write(to: dir.appendingPathComponent("queue.json"), options: .atomic) }
    }

    private func loadCache() {
        let plain = JSONDecoder()
        if let d = try? Data(contentsOf: dir.appendingPathComponent("cache.json")),
           let c = try? plain.decode(Cache.self, from: d) {
            today = c.today
            openTasks = c.openTasks
            projects = c.projects
        }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("queue.json")),
           let q = try? plain.decode([PendingWrite].self, from: d) {
            pending = q
        }
    }
}
