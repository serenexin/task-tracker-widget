// `--snapshot DIR`: saves PNGs of the real window content (pill, then each panel view) for visual review.
// Reads the window's own drawing, so it needs no Screen Recording permission.
import AppKit

@MainActor
enum Snapshot {
    static func run(controller: PanelController, store: Store, dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let steps: [(String, () -> Void)] = [
            ("1-pill", { store.expanded = false }),
            ("2-today", { store.expanded = true; store.tab = .today; store.overlay = nil }),
            ("3-edit", { store.editingId = store.today?.tasks.first?.id }),
            ("4-quadrant", { store.editingId = nil; store.tab = .quadrant }),
            ("5-project", { store.tab = .project }),
            ("6-activity", { store.overlay = .activity; Task { await store.loadActivity() } }),
            ("7-trash", { store.overlay = .trash; Task { await store.loadTrash() } }),
            ("8-ask-done", { store.windowMode = .shown; store.overlay = nil; store.tab = .today; store.expanded = false; store.askDone = store.today?.tasks.first ?? store.openTasks.first }),
        ]
        func step(_ i: Int) {
            guard i < steps.count else { store.overlay = nil; store.tab = .today; store.expanded = false; exit(0) }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                save(controller.panel, dir.appendingPathComponent("\(steps[i].0).png"))
                step(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { step(0) }
    }

    static func save(_ window: NSWindow, _ url: URL) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Paint a backing colour so translucent material shows up in the file.
        let out = NSImage(size: view.bounds.size)
        out.lockFocus()
        NSColor.windowBackgroundColor.setFill()
        view.bounds.fill()
        rep.draw(in: view.bounds)
        out.unlockFocus()
        if let tiff = out.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
