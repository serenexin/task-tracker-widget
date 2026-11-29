// Collapsed state: the one task to do now, a tick box and the 25 minute timer.
import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Group {
            if store.windowMode == .tucked { EdgeTabView() }
            else if store.expanded { PanelView() } else { PillView() }
        }
        .background(.regularMaterial)
    }
}

func clock(_ seconds: Int) -> String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }

struct PillView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 8) {
            if let t = store.currentTask {
                Text(t.overdue ? "🔥" : t.quadrantValue.emoji).font(.system(size: 13))
                CheckBox(done: false) { store.complete(t) }
                Text(t.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if t.byAgent { Text("🤖").font(.system(size: 11)) }
                Spacer(minLength: 4)
                timer(for: t)
            } else {
                Text(store.hasKey ? (store.today == nil ? "连接中…" : "✓ 今天的都做完了") : "🔑 还没有钥匙")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            if !store.online { Image(systemName: "wifi.slash").foregroundStyle(.secondary).help("离线中,改动会排队") }
            Button { store.expanded = true } label: {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
            }
            .buttonStyle(.plain)
            .help("展开")
            WindowButtons()
        }
        .padding(.horizontal, 12)
        .frame(width: PanelController.pillSize.width, height: PanelController.pillSize.height)
        .background(store.hasOverdue ? Color.red.opacity(0.28) : Color.clear)
    }

    @ViewBuilder
    private func timer(for t: TaskItem) -> some View {
        if let remaining = store.focusRemaining, store.today?.focus?.taskId == t.id {
            Button { store.stopFocus() } label: {
                HStack(spacing: 3) {
                    Text(clock(remaining)).monospacedDigit()
                    Image(systemName: "stop.fill").font(.system(size: 9))
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
            .help("停止计时")
        } else if let b = store.breakRemaining {
            Text("☕️ \(clock(b))").monospacedDigit().font(.system(size: 12)).foregroundStyle(.secondary)
        } else {
            Button { store.startFocus(t) } label: {
                HStack(spacing: 3) {
                    Text("25:00").monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: "play.fill").font(.system(size: 10))
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .help("开始 25 分钟")
        }
    }
}

struct CheckBox: View {
    var done: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: done ? "checkmark.square.fill" : "square")
                .font(.system(size: 15))
                .foregroundStyle(done ? Color.green : Color.primary)
        }
        .buttonStyle(.plain)
        .help(done ? "改回没做" : "打勾")
    }
}

/// Tuck to the screen edge, then close. Same pair on the pill and on the expanded panel.
struct WindowButtons: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 8) {
            Button { store.windowMode = .tucked } label: {
                Image(systemName: "rectangle.righthalf.inset.filled.arrow.right").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("收到萤幕边")
            Button { store.windowMode = .closed } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.plain)
            .help("关掉(在上方选单列点 ✓ 叫回来)")
        }
        .foregroundStyle(.secondary)
    }
}

/// The thin tab at the screen edge: state colour and today's open count. One click brings the pill back.
struct EdgeTabView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Button { store.windowMode = .shown } label: {
            VStack(spacing: 2) {
                Text("\(store.today?.counts.open ?? 0)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                Image(systemName: "checklist").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(width: PanelController.tabSize.width, height: PanelController.tabSize.height)
            .background(store.hasOverdue ? Color.red : Color.accentColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("点一下叫回 Task Widget")
    }
}
