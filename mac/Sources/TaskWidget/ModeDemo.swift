// `--mode-demo`: walks shown → tucked → shown → closed → shown through the same calls the buttons
// make, printing what the window server sees after each step. For verification without clicks.
import AppKit

@MainActor
enum ModeDemo {
    static func run(controller: PanelController, store: Store) {
        let steps: [(String, () -> Void)] = [
            ("start", {}),
            ("tuck button", { store.windowMode = .tucked }),
            ("click the tab", { store.windowMode = .shown }),
            ("close button", { store.windowMode = .closed }),
            ("menu bar click", { controller.showFromMenu() }),
        ]
        func step(_ i: Int) {
            guard i < steps.count else { exit(0) }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let p = controller.panel
                let vf = (p.screen ?? NSScreen.main)?.visibleFrame ?? .zero
                let edge = p.frame.minX <= vf.minX + 0.5 ? "left edge" : p.frame.maxX >= vf.maxX - 0.5 ? "right edge" : "not at edge"
                print("\(steps[i].0): mode=\(store.windowMode.rawValue) visible=\(p.isVisible) level=\(p.level.rawValue) size=\(Int(p.frame.width))x\(Int(p.frame.height)) \(edge)")
                step(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { step(0) }
    }
}
