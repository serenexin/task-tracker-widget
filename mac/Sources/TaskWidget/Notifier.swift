// Mac notifications: only for tasks that have a due time (30 minutes before), plus the end of a focus round.
import Foundation
import UserNotifications

final class Notifier {
    static let leadMinutes = 30
    private lazy var center = UNUserNotificationCenter.current() // lazy: the demo never asks for it
    private let firedKey = "notifiedDue"

    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            print("notifications allowed=\(granted)")
        }
    }

    /// Exactly one reminder per (task, due moment). Rescheduled on every refresh.
    func reschedule(_ tasks: [TaskItem]) {
        // `scheduled` = every reminder already handed to macOS (pending or delivered). The id carries the
        // due moment, so moving a due time makes a new reminder and drops the old one.
        var scheduled = Set(prefs.stringArray(forKey: firedKey) ?? [])
        var live = Set<String>()
        var wanted: [String: (TaskItem, Date)] = [:]
        let now = Date()
        for t in tasks where !t.isDone && !t.inTrash {
            guard let due = Notifier.dueDate(t), due > now else { continue }
            let id = "due-\(t.id)-\(t.dueDate ?? "")-\(t.dueTime ?? "")"
            live.insert(id)
            if !scheduled.contains(id) { wanted[id] = (t, due.addingTimeInterval(TimeInterval(-Notifier.leadMinutes * 60))) }
        }
        center.getPendingNotificationRequests { [center] requests in
            let stale = requests.map(\.identifier).filter { $0.hasPrefix("due-") && !live.contains($0) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }
        for (id, (t, fire)) in wanted {
            let content = UNMutableNotificationContent()
            content.title = "⏰ \(t.title)"
            content.body = "\(t.dueTime ?? "") 到期"
            content.sound = .default
            let interval = max(1, fire.timeIntervalSince(now))
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            scheduled.insert(id) // inside the 30 minute window it fires within a second, once
            print("reminder scheduled task=\(t.id) in=\(Int(interval))s")
        }
        // Forget reminders that are no longer live (due moved, done, past), so moving a due time
        // back to an earlier value schedules it again.
        prefs.set(Array(scheduled.intersection(live)), forKey: firedKey)
    }

    func focusDone(title: String) {
        let content = UNMutableNotificationContent()
        content.title = "25 分钟到了"
        content.body = title.isEmpty ? "休息 5 分钟" : "\(title) · 休息 5 分钟"
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "focus-\(UUID().uuidString)", content: content, trigger: nil))
    }

    static func dueDate(_ t: TaskItem) -> Date? {
        guard let d = t.dueDate, let time = t.dueTime else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Clock.zone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: "\(d) \(time)")
    }
}
