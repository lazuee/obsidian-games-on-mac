import AppKit
import ObsidianCore

/// The app in Contents/Helpers that the launcher's Check for Updates… and Clear Data… open
/// (patch 027). Unlike the main app it has no Dock icon, so the launcher's Dock icon stays the
/// only one.
@main
@MainActor
enum Helper {
    // NSApplication does not keep its delegate.
    private static var delegate: (any NSApplicationDelegate)?

    static func main() {
        NSApplication.shared.mainMenu = menu()
        if let request = ClearDataRequest(arguments: CommandLine.arguments) {
            guard ClearDataHelper.claimWindow() else {
                ClearDataHelper.showExistingWindow()
                exit(0)
            }
            delegate = ClearDataHelper(request)
        } else {
            delegate = Updater()
        }
        NSApplication.shared.delegate = delegate
        NSApplication.shared.run()
    }

    /// Never shown (LSUIElement), but its key equivalents still quit and close.
    private static func menu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let item = NSMenuItem()
        item.submenu = app
        let main = NSMenu()
        main.addItem(item)
        return main
    }

    /// The Obsidian Games app this one sits in, as Contents/Helpers/<this>.app. Quits when it is
    /// anywhere else.
    static func hostApp() -> Bundle? {
        if let app = Bundle(url: Bundle.main.bundleURL.parent.parent.parent),
           app.bundleIdentifier == BundleInfo.installerID { return app }
        NSLog("Obsidian Games Helper must run inside Obsidian Games.app.")
        NSApp.terminate(nil)
        return nil
    }

    /// Runs `raise` each time the launcher comes forward. Without a Dock icon, a window behind
    /// the launcher could not be brought back, so it stays above like a child window.
    static func follow(_ launcher: pid_t?, raise: @escaping @MainActor () -> Void) {
        guard let launcher else { return }
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier == launcher else { return }
            MainActor.assumeIsolated { raise() }
        }
    }

    /// Quits the launcher the way its Quit item does, so Wine shuts down with it (patch 029), then
    /// runs `then`, after 20 seconds even if it is still open. False, without running it, when
    /// there is no launcher to quit.
    static func quit(_ launcher: pid_t?, then: @escaping @MainActor () -> Void) -> Bool {
        guard let launcher, let app = NSRunningApplication(processIdentifier: launcher) else { return false }
        app.terminate()
        Task {
            for _ in 0..<100 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(200)) }
            then()
        }
        return true
    }
}
