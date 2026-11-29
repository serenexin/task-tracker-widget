// Expanded state: today list (first), quadrants, projects, recent changes and trash.
import SwiftUI

struct PanelView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch store.overlay {
                case .activity: ActivityView()
                case .trash: TrashView()
                case nil:
                    switch store.tab {
                    case .today: TodayView()
                    case .quadrant: QuadrantView()
                    case .project: ProjectView()
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            if let m = store.message {
                HStack {
                    Text(m).font(.system(size: 11)).foregroundStyle(.red).lineLimit(2)
                    Spacer()
                    Button("好") { store.message = nil }.buttonStyle(.plain).font(.system(size: 11))
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
            }
            Divider()
            Picker("", selection: $store.tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            .onChange(of: store.tab) { store.overlay = nil }
        }
        .frame(width: PanelController.panelSize.width, height: PanelController.panelSize.height)
    }

    private var header: some View {
        HStack(spacing: 10) {
            let c = store.today?.counts
            Text("今天").font(.system(size: 15, weight: .bold))
            Text("\(c?.done ?? 0)/\(c?.total ?? 0) ✓").font(.system(size: 13)).foregroundStyle(.secondary)
            if (c?.overdue ?? 0) > 0 { Text("🔥 \(c!.overdue)").font(.system(size: 12)) }
            Spacer()
            if !store.online { Image(systemName: "wifi.slash").foregroundStyle(.secondary).help("离线中,改动会排队") }
            if !store.pending.isEmpty { Text("⇡\(store.pending.count)").font(.system(size: 11)).foregroundStyle(.secondary) }
            iconButton("clock.arrow.circlepath", "最近改动", active: store.overlay == .activity) {
                store.overlay = store.overlay == .activity ? nil : .activity
                Task { await store.loadActivity() }
            }
            iconButton("trash", "垃圾桶", active: store.overlay == .trash) {
                store.overlay = store.overlay == .trash ? nil : .trash
                Task { await store.loadTrash() }
            }
            iconButton("chevron.up", "收起", active: false) { store.expanded = false }
            WindowButtons()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func iconButton(_ symbol: String, _ help: String, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct TodayView: View {
    @EnvironmentObject var store: Store
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !store.hasKey {
                        Text("🔑 还没有钥匙。跑一次 install 脚本就会放进 Keychain。").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(store.today?.tasks ?? []) { TaskRow(task: $0) }
                    if let done = store.today?.done, !done.isEmpty {
                        Text("今天完成").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8)
                        ForEach(done) { TaskRow(task: $0, compact: true) }
                    }
                }
                .padding(8)
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(.secondary)
                TextField("想到什么打这里…", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { store.quickAdd(draft); draft = "" }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05))
        }
    }
}

struct QuadrantView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow { cell(.urgentImportant); cell(.important) }
            GridRow { cell(.urgent); cell(.later) }
        }
        .padding(8)
    }

    private func cell(_ q: Quadrant) -> some View {
        let tasks = store.openTasks.filter { $0.quadrantValue == q }
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(q.emoji) \(q.label)  \(tasks.count)").font(.system(size: 11, weight: .bold))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(tasks) { t in
                        HStack(spacing: 4) {
                            CheckBox(done: false) { store.complete(t) }
                            Text(t.title).font(.system(size: 11)).lineLimit(1)
                            if t.byAgent { Text("🤖").font(.system(size: 9)) }
                            if t.overdue { Text("🔥").font(.system(size: 9)) }
                        }
                        .draggable(String(t.id))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .dropDestination(for: String.self) { items, _ in
            for s in items { if let id = Int(s) { store.setQuadrant(id, q) } }
            return true
        }
    }
}

struct ProjectView: View {
    @EnvironmentObject var store: Store
    @State private var selected: Int? = nil
    @State private var newName = ""
    @State private var renaming: Int? = nil
    @State private var renameText = ""

    private var tops: [Project] { store.projects.filter { $0.parentId == nil } }
    private func children(_ p: Project) -> [Project] { store.projects.filter { $0.parentId == p.id } }
    private func tasks(_ id: Int?) -> [TaskItem] { store.openTasks.filter { $0.projectId == id } }

    var body: some View {
        VStack(spacing: 0) {
            Picker("显示", selection: $selected) {
                Text("全部 Project").tag(Int?.none)
                ForEach(tops) { Text($0.name).tag(Int?.some($0.id)) }
            }
            .padding(8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(tops.filter { selected == nil || $0.id == selected }) { p in
                        projectHeader(p, level: 0)
                        ForEach(tasks(p.id)) { TaskRow(task: $0, compact: true).padding(.leading, 10) }
                        ForEach(children(p)) { c in
                            projectHeader(c, level: 1)
                            ForEach(tasks(c.id)) { TaskRow(task: $0, compact: true).padding(.leading, 26) }
                        }
                    }
                    if selected == nil, !tasks(nil).isEmpty {
                        Text("没有 Project").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).padding(.top, 6)
                        ForEach(tasks(nil)) { TaskRow(task: $0, compact: true).padding(.leading, 10) }
                    }
                }
                .padding(8)
            }
            HStack {
                Image(systemName: "folder.badge.plus").foregroundStyle(.secondary)
                TextField(selected == nil ? "新 Project…" : "新子 Project…", text: $newName)
                    .textFieldStyle(.plain)
                    .onSubmit { store.addProject(newName, parent: selected); newName = "" }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05))
        }
    }

    @ViewBuilder
    private func projectHeader(_ p: Project, level: Int) -> some View {
        HStack {
            if renaming == p.id {
                TextField("名字", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { store.renameProject(p, renameText); renaming = nil }
            } else {
                Text("\(level == 0 ? "📁" : "↳") \(p.name)")
                    .font(.system(size: level == 0 ? 13 : 12, weight: .bold))
                Text("\(p.openCount)").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.leading, CGFloat(level) * 16)
        .padding(.top, 6)
        .contextMenu {
            Button("改名") { renameText = p.name; renaming = p.id }
            Button("收起来") { store.archiveProject(p) }
        }
    }
}

struct ActivityView: View {
    @EnvironmentObject var store: Store

    private static let actionNames: [String: String] = [
        "create": "加了", "update": "改了", "complete": "打勾", "reopen": "取消打勾", "delete": "删了",
        "restore": "还原", "plan_today": "排今天", "undo": "还原", "project_create": "开 Project",
        "project_update": "改 Project", "project_archive": "收起 Project", "focus_start": "开始计时", "focus_stop": "停止计时",
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                Text("最近改动").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                ForEach(store.activity.filter { !$0.action.hasPrefix("focus") }) { a in
                    HStack(alignment: .top, spacing: 6) {
                        Text(a.actor == "agent" ? "🤖" : "🙂")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Self.actionNames[a.action] ?? a.action) · \(a.title ?? "")")
                                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                            if !summary(a).isEmpty {
                                Text(summary(a)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Text(time(a.at)).font(.system(size: 10)).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        if a.undoable {
                            Button("还原") { store.undo(a) }.font(.system(size: 11))
                        } else if a.undoneAt != nil {
                            Text("已还原").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                }
            }
            .padding(10)
        }
    }

    private func summary(_ a: Activity) -> String {
        guard a.action == "update" || a.action == "plan_today" || a.action == "project_update" else { return "" }
        return a.changes.keys.sorted().compactMap { k in
            guard let c = a.changes[k] else { return nil }
            return "\(k): \(c.from?.display ?? "空") → \(c.to?.display ?? "空")"
        }.joined(separator: " · ")
    }

    private func time(_ iso: String) -> String {
        guard let d = JSON.parseDate(iso) else { return "" }
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f.string(from: d)
    }
}

struct TrashView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                Text("垃圾桶 · 留 30 天").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                if store.trash.isEmpty { Text("空的").font(.system(size: 12)).foregroundStyle(.secondary) }
                ForEach(store.trash) { t in
                    HStack {
                        Text("🗑️")
                        Text(t.title).font(.system(size: 12)).lineLimit(1)
                        if t.byAgent { Text("🤖").font(.system(size: 10)) }
                        Spacer()
                        Button("还原") { store.restore(t) }.font(.system(size: 11))
                    }
                    Divider()
                }
            }
            .padding(10)
        }
    }
}
