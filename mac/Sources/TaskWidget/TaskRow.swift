// One task line, and its inline editor (every field editable).
import SwiftUI

struct TaskRow: View {
    @EnvironmentObject var store: Store
    let task: TaskItem
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(marker).font(.system(size: 12))
                CheckBox(done: task.isDone) { task.isDone ? store.reopen(task) : store.complete(task) }
                Text(task.title)
                    .font(.system(size: compact ? 12 : 13, weight: task.isDone ? .regular : .medium))
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? .secondary : .primary)
                    .lineLimit(compact ? 1 : 2)
                Spacer(minLength: 2)
                if task.byAgent { Text("🤖").font(.system(size: 11)).help("AI 加的或排的") }
                if !compact, let chip = dueChip { chip }
                if task.isPendingCreate { Image(systemName: "icloud.and.arrow.up").foregroundStyle(.secondary).help("等待同步") }
                else if !task.isDone { DoNowButton(task: task, compact: compact) }
            }
            if task.needsAnswer, let q = task.question, !compact {
                Text("❓ \(q)").font(.system(size: 11)).foregroundStyle(.orange).padding(.leading, 34)
            }
            if store.editingId == task.id { TaskEditor(task: task) }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(rowColor, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !task.isPendingCreate else { return }
            store.editingId = store.editingId == task.id ? nil : task.id
        }
    }

    private var marker: String {
        if task.overdue { return "🔥" }
        if task.needsAnswer { return "❓" }
        return task.quadrantValue.emoji
    }

    private var rowColor: Color {
        if task.isDone { return .clear }
        if task.overdue { return Color.red.opacity(0.18) }
        if task.dueSoon { return Color.orange.opacity(0.22) }
        if task.dueToday { return Color.orange.opacity(0.10) }
        return Color.primary.opacity(0.04)
    }

    private var dueChip: Text? {
        if task.isDone { return nil }
        if task.overdue { return Text("已过期").font(.system(size: 10, weight: .semibold)).foregroundColor(.red) }
        if task.dueToday, let t = task.dueTime { return Text("⏰ \(t)").font(.system(size: 10)).foregroundColor(.orange) }
        if let d = task.dueDate { return Text(String(d.dropFirst(5))).font(.system(size: 10)).foregroundColor(.secondary) }
        return nil
    }
}

/// "现在做这个": starts this task's 25 minutes and folds to the pill. While it runs, shows the countdown; tap to stop.
struct DoNowButton: View {
    @EnvironmentObject var store: Store
    let task: TaskItem
    var compact = false

    var body: some View {
        if store.isTiming(task), let remaining = store.focusRemaining {
            Button { store.stopFocus() } label: {
                HStack(spacing: 3) {
                    Text(clock(remaining)).monospacedDigit()
                    Image(systemName: "stop.fill").font(.system(size: 8))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .help("正在做,点一下停止计时")
        } else {
            Button { store.doNow(task) } label: {
                if compact {
                    Image(systemName: "play.circle.fill").font(.system(size: 14))
                } else {
                    Label("现在做", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .help("现在做这个:开始 25 分钟计时")
        }
    }
}

struct TaskEditor: View {
    @EnvironmentObject var store: Store
    let task: TaskItem

    @State private var title = ""
    @State private var notes = ""
    @State private var projectId: Int? = nil
    @State private var urgent = false
    @State private var important = false
    @State private var hasDue = false
    @State private var due = Date()
    @State private var hasTime = false
    @State private var time = Date()
    @State private var onToday = false
    @State private var answer = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("标题", text: $title).textFieldStyle(.roundedBorder)
            Picker("Project", selection: $projectId) {
                Text("没有 Project").tag(Int?.none)
                ForEach(store.projects) { p in
                    Text(p.parentId == nil ? p.name : "　↳ \(p.name)").tag(Int?.some(p.id))
                }
            }
            HStack {
                Toggle("急", isOn: $urgent)
                Toggle("重要", isOn: $important)
                Toggle("今天做", isOn: $onToday)
            }
            HStack {
                Toggle("到期日", isOn: $hasDue)
                if hasDue { DatePicker("", selection: $due, displayedComponents: .date).labelsHidden().datePickerStyle(.field) }
            }
            if hasDue {
                HStack {
                    Toggle("钟点", isOn: $hasTime)
                    if hasTime { DatePicker("", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field) }
                }
            }
            if let q = task.question {
                Text("❓ \(q)").font(.system(size: 11)).foregroundStyle(.orange)
                TextField("回答 AI", text: $answer).textFieldStyle(.roundedBorder)
            }
            TextField("备注", text: $notes, axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder)
            HStack {
                Button(role: .destructive) { store.delete(task) } label: { Label("删", systemImage: "trash") }
                Spacer()
                Button("取消") { store.editingId = nil }
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12))
        .toggleStyle(.checkbox)
        .padding(.top, 4)
        .onAppear(perform: load)
    }

    private static var dayFormat: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Clock.zone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    private static var timeFormat: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Clock.zone
        f.dateFormat = "HH:mm"
        return f
    }

    private func load() {
        title = task.title
        notes = task.notes ?? ""
        projectId = task.projectId
        urgent = task.urgent
        important = task.important
        hasDue = task.dueDate != nil
        if let d = task.dueDate, let v = Self.dayFormat.date(from: d) { due = v }
        hasTime = task.dueTime != nil
        if let t = task.dueTime, let v = Self.timeFormat.date(from: t) { time = v }
        onToday = task.todayDate == store.today?.date
        answer = task.answer ?? ""
    }

    /// Sends only the fields that changed.
    private func save() {
        var f: [String: Any] = [:]
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty && cleanTitle != task.title { f["title"] = cleanTitle }
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if n != (task.notes ?? "") { f["notes"] = n.isEmpty ? NSNull() : n }
        if projectId != task.projectId { f["project_id"] = projectId.map { $0 as Any } ?? NSNull() }
        if urgent != task.urgent { f["urgent"] = urgent }
        if important != task.important { f["important"] = important }
        let newDue: String? = hasDue ? Self.dayFormat.string(from: due) : nil
        let newTime: String? = hasDue && hasTime ? Self.timeFormat.string(from: time) : nil
        if newDue != task.dueDate { f["due_date"] = newDue ?? NSNull() }
        if newTime != task.dueTime { f["due_time"] = newTime ?? NSNull() }
        let wasToday = task.todayDate == store.today?.date
        if onToday != wasToday { f["today_date"] = onToday ? Store.localToday() : NSNull() }
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if task.question != nil && a != (task.answer ?? "") { f["answer"] = a.isEmpty ? NSNull() : a }
        store.update(task, f)
        store.editingId = nil
    }
}
