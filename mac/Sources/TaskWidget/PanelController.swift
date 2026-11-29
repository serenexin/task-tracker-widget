// The one floating window. Always above every app, every Space and full screen apps.
// There is deliberately no control that lowers its level; to get it out of the way she tucks it
// into a thin tab at a screen edge, or closes it (the menu bar icon brings it back).
import AppKit
import Combine
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }   // typing in quick add without activating the app
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let pillSize = NSSize(width: 320, height: 44)
    static let panelSize = NSSize(width: 380, height: 560)
    static let tabSize = NSSize(width: 14, height: 56)
    static let level = NSWindow.Level.statusBar
    /// Gap kept from the screen edge when the pill comes back, so it does not tuck again at once.
    static let edgeGap: CGFloat = 24

    let panel: FloatingPanel
    private let store: Store
    private var movingProgrammatically = false
    private var statusItem: NSStatusItem?
    private var bag = Set<AnyCancellable>()

    init(store: Store) {
        self.store = store
        panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: PanelController.pillSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        super.init()
        panel.isFloatingPanel = true // must come before `level`: this setter resets the level to .floating
        panel.level = PanelController.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.delegate = self
        let host = NSHostingView(rootView: RootView().environmentObject(store))
        host.wantsLayer = true
        host.layer?.cornerRadius = 12
        host.layer?.masksToBounds = true
        panel.contentView = host
        store.onExpandChange = { [weak self] expanded in self?.applySize(expanded: expanded, animate: true) }
        store.onModeChange = { [weak self] mode in self?.apply(mode: mode) }
        setUpMenuBar()
        apply(mode: store.windowMode)
    }

    // MARK: modes

    func apply(mode: WindowMode) {
        switch mode {
        case .shown:
            placePill()
            (panel.contentView?.layer)?.cornerRadius = 12
            panel.orderFrontRegardless()
        case .tucked:
            if store.expanded { store.expanded = false } // applySize ignores this while tucked
            placeTab()
            (panel.contentView?.layer)?.cornerRadius = 4
            panel.orderFrontRegardless()
        case .closed:
            panel.orderOut(nil)
        }
        updateMenuBar()
    }

    private func setFrame(_ frame: NSRect, animate: Bool = false) {
        movingProgrammatically = true
        panel.setFrame(frame, display: true, animate: animate)
        movingProgrammatically = false
    }

    /// The pill / panel at its saved top-left corner, kept a little away from the screen edges.
    private func placePill() {
        let size = store.expanded ? PanelController.panelSize : PanelController.pillSize
        let d = prefs
        var frame: NSRect
        if d.object(forKey: "topLeftX") != nil {
            frame = NSRect(x: d.double(forKey: "topLeftX"), y: d.double(forKey: "topLeftY") - size.height,
                           width: size.width, height: size.height)
        } else {
            let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            frame = NSRect(x: vf.maxX - size.width - 20, y: vf.maxY - size.height - 12, width: size.width, height: size.height)
        }
        frame = clampToScreen(frame)
        if let vf = screen(for: frame)?.visibleFrame {
            frame.origin.x = min(max(frame.minX, vf.minX + PanelController.edgeGap), vf.maxX - frame.width - PanelController.edgeGap)
        }
        setFrame(frame)
    }

    /// The thin tab on the screen edge nearest to where the pill was, at the pill's height.
    private func placeTab() {
        let d = prefs
        let pill = d.object(forKey: "topLeftX") != nil
            ? NSRect(x: d.double(forKey: "topLeftX"), y: d.double(forKey: "topLeftY") - PanelController.pillSize.height,
                     width: PanelController.pillSize.width, height: PanelController.pillSize.height)
            : panel.frame
        let vf = (screen(for: clampToScreen(pill)) ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let left = pill.midX < vf.midX
        let size = PanelController.tabSize
        let y = min(max(pill.maxY - size.height, vf.minY), vf.maxY - size.height)
        setFrame(NSRect(x: left ? vf.minX : vf.maxX - size.width, y: y, width: size.width, height: size.height))
    }

    /// Keeps the top-left corner where it was when switching pill ⇄ panel.
    func applySize(expanded: Bool, animate: Bool) {
        guard store.windowMode == .shown else { return }
        let size = expanded ? PanelController.panelSize : PanelController.pillSize
        let old = panel.frame
        setFrame(clampToScreen(NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height)), animate: animate)
        if expanded { panel.makeKey() }
        saveTopLeft()
    }

    private func screen(for frame: NSRect) -> NSScreen? {
        NSScreen.screens.max { $0.visibleFrame.intersection(frame).area < $1.visibleFrame.intersection(frame).area }
    }

    /// If the saved display is gone (or the window is mostly off screen), bring it back.
    func clampToScreen(_ frame: NSRect) -> NSRect {
        let screens = NSScreen.screens
        guard let screen = screen(for: frame), screen.visibleFrame.intersection(frame).area > 0 else {
            let vf = (NSScreen.main ?? screens[0]).visibleFrame
            return NSRect(x: vf.maxX - frame.width - 20, y: vf.maxY - frame.height - 12, width: frame.width, height: frame.height)
        }
        let vf = screen.visibleFrame
        var f = frame
        f.origin.x = min(max(f.minX, vf.minX), vf.maxX - f.width)
        f.origin.y = min(max(f.minY, vf.minY), vf.maxY - f.height)
        return f
    }

    private func saveTopLeft() {
        prefs.set(panel.frame.minX, forKey: "topLeftX")
        prefs.set(panel.frame.maxY, forKey: "topLeftY")
    }

    func windowDidMove(_ notification: Notification) {
        guard !movingProgrammatically else { return }
        switch store.windowMode {
        case .shown:
            saveTopLeft()
            // Dragging the pill against the left or right edge of the screen tucks it.
            if !store.expanded, NSEvent.pressedMouseButtons != 0, let vf = screen(for: panel.frame)?.visibleFrame,
               panel.frame.minX <= vf.minX + 1 || panel.frame.maxX >= vf.maxX - 1 {
                store.windowMode = .tucked
            }
        case .tucked:
            // The tab can be slid up and down its edge; remember the height for the pill.
            prefs.set(panel.frame.maxY + (PanelController.pillSize.height - PanelController.tabSize.height) / 2,
                                      forKey: "topLeftY")
        case .closed:
            break
        }
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if store.windowMode == .shown { setFrame(clampToScreen(panel.frame)) }
    }

    @objc func screensChanged() {
        switch store.windowMode {
        case .shown: setFrame(clampToScreen(panel.frame)); panel.orderFrontRegardless()
        case .tucked: placeTab(); panel.orderFrontRegardless()
        case .closed: break
        }
    }

    // MARK: menu bar

    private func setUpMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(menuBarClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.toolTip = "Task Widget:点一下显示;右键有「Quit」"
        statusItem = item
        store.$today.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateMenuBar() }.store(in: &bag)
        updateMenuBar()
    }

    private func updateMenuBar() {
        let open = store.today?.counts.open ?? 0
        statusItem?.button?.title = "✓ \(open)"
    }

    /// Left click: show the pill. Right click (or ctrl-click): small menu with Show and Quit.
    @objc private func menuBarClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            menu.addItem(withTitle: "显示 Task Widget", action: #selector(showFromMenu), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Task Widget", action: #selector(quit), keyEquivalent: "q").target = self
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            showFromMenu()
        }
    }

    @objc func showFromMenu() {
        if store.windowMode == .shown { panel.orderFrontRegardless() } else { store.windowMode = .shown }
    }

    @objc private func quit() {
        // Quitting on purpose: launchd's KeepAlive only restarts after a crash, not a clean exit.
        NSApp.terminate(nil)
    }
}

extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
