// Entry point. No Dock icon (LSUIElement + accessory policy).
//   TaskWidget                     run the panel
//   TaskWidget --import-key        read a key from stdin into the Keychain (never echoed)
//   TaskWidget --set-base-url URL  point the panel at an API
//   TaskWidget --demo           made-up tasks; touches no key, network or saved data
//   TaskWidget --selftest          print window facts for verification and exit
import AppKit

let args = CommandLine.arguments
setvbuf(stdout, nil, _IOLBF, 0) // line-buffered so launchd's log file gets each line at once

// The demo runs alone, or with the two flags that only look at the window. Checked before anything
// else, so no demo run can reach the Keychain or the saved API address.
if Demo.on {
    let allowed: Set<String> = ["--demo", "--snapshot", "--mode-demo"]
    if let extra = args.dropFirst().first(where: { $0.hasPrefix("--") && !allowed.contains($0) }) {
        FileHandle.standardError.write(Data("--demo runs with --snapshot DIR or --mode-demo only; remove \(extra)\n".utf8))
        exit(2)
    }
}

if args.contains("--import-key") {
    let key = (readLine(strippingNewline: true) ?? "").trimmingCharacters(in: .whitespaces)
    guard key.hasPrefix("tw_") else { FileHandle.standardError.write(Data("no key on stdin\n".utf8)); exit(2) }
    let status = Keychain.save(key)
    print(status == errSecSuccess ? "key saved to Keychain" : "keychain error \(status)")
    exit(status == errSecSuccess ? 0 : 1)
}

if let i = args.firstIndex(of: "--set-base-url"), i + 1 < args.count {
    guard APIClient.isAllowedBaseURL(args[i + 1]) else {
        FileHandle.standardError.write(Data("refused: use https://, or http://127.0.0.1 for local\n".utf8))
        exit(2)
    }
    prefs.set(args[i + 1], forKey: "apiBaseURL")
    print("base url set")
    exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: PanelController?
    let store = MainActor.assumeIsolated { Store() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let c = PanelController(store: store)
            controller = c
            NotificationCenter.default.addObserver(c, selector: #selector(PanelController.screensChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
            NSWorkspace.shared.notificationCenter.addObserver(c, selector: #selector(PanelController.screensChanged),
                                                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            store.start()
            if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
                Snapshot.run(controller: c, store: store, dir: URL(fileURLWithPath: args[i + 1]))
            }
            if args.contains("--mode-demo") { ModeDemo.run(controller: c, store: store) }
            if args.contains("--selftest") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    let p = c.panel
                    let cb = p.collectionBehavior
                    print("mode=\(self.store.windowMode.rawValue) level=\(p.level.rawValue) statusBar=\(NSWindow.Level.statusBar.rawValue) allSpaces=\(cb.contains(.canJoinAllSpaces)) fullScreenAux=\(cb.contains(.fullScreenAuxiliary)) hidesOnDeactivate=\(p.hidesOnDeactivate) visible=\(p.isVisible) frame=\(p.frame) key=\(Keychain.read() != nil) online=\(self.store.online) today=\(self.store.today?.tasks.count ?? -1)")
                    exit(p.level == PanelController.level && (p.isVisible || self.store.windowMode == .closed) ? 0 : 1)
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
