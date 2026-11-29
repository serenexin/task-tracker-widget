// The JSON shapes the API returns. Field names mirror the API (snake_case decoded).
import Foundation

struct TaskItem: Codable, Identifiable, Equatable {
    var id: Int
    var title: String
    var notes: String?
    var projectId: Int?
    var urgent: Bool
    var important: Bool
    var quadrant: String
    var dueDate: String?
    var dueTime: String?
    var todayDate: String?
    var todaySort: Int?
    var status: String
    var completedAt: String?
    var question: String?
    var answer: String?
    var needsAnswer: Bool
    var overdue: Bool
    var dueToday: Bool
    var dueSoon: Bool
    var byAgent: Bool
    var focusSeconds: Int
    var inTrash: Bool
    var deletedAt: String?

    var isDone: Bool { status == "done" }
    /// Offline-created tasks get a negative id until the server answers.
    var isPendingCreate: Bool { id < 0 }
}

struct Counts: Codable, Equatable {
    var total: Int
    var done: Int
    var open: Int
    var overdue: Int
    var needsAnswer: Int
}

struct FocusSession: Codable, Equatable {
    var id: Int
    var taskId: Int
    var startedAt: String
}

struct TodayResponse: Codable, Equatable {
    var date: String
    var counts: Counts
    var currentTaskId: Int?
    var focus: FocusSession?
    var tasks: [TaskItem]
    var done: [TaskItem]
    var timezone: String? = nil
}

/// The timezone dates are written and read in. It follows the API (`/today` carries it), so the panel and the
/// API always agree on what "today" is; before the first answer it is this Mac's own.
enum Clock {
    static var zone: TimeZone = .current
}

struct TaskList: Codable { var tasks: [TaskItem] }

struct Project: Codable, Identifiable, Equatable {
    var id: Int
    var parentId: Int?
    var name: String
    var color: String?
    var icon: String?
    var sort: Int
    var archived: Bool
    var openCount: Int
}

struct ProjectList: Codable { var projects: [Project] }

struct Change: Codable, Equatable {
    var from: JSONValue?
    var to: JSONValue?
}

struct Activity: Codable, Identifiable, Equatable {
    var id: Int
    var at: String
    var actor: String
    var action: String
    var taskId: Int?
    var projectId: Int?
    var title: String?
    var changes: [String: Change]
    var undoneAt: String?
    var undoable: Bool
}

struct ActivityList: Codable { var activity: [Activity] }
struct SyncResponse: Codable { var rev: Int; var date: String }

/// Loose JSON value, only used to show "from → to" in recent changes.
enum JSONValue: Codable, Equatable {
    case string(String), number(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    var display: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "是" : "否"
        case .null: return "空"
        }
    }
}

enum Quadrant: String, CaseIterable {
    case urgentImportant = "urgent_important", important, urgent, later

    var emoji: String {
        switch self {
        case .urgentImportant: return "🔴"
        case .important: return "🟡"
        case .urgent: return "🔵"
        case .later: return "⚪"
        }
    }

    var label: String {
        switch self {
        case .urgentImportant: return "急+重要"
        case .important: return "重要"
        case .urgent: return "急"
        case .later: return "之后"
        }
    }

    var flags: (urgent: Bool, important: Bool) {
        switch self {
        case .urgentImportant: return (true, true)
        case .important: return (false, true)
        case .urgent: return (true, false)
        case .later: return (false, false)
        }
    }
}

extension TaskItem {
    var quadrantValue: Quadrant { Quadrant(rawValue: quadrant) ?? .later }
}

enum JSON {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
