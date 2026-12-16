import AppKit
import Sparkle

/// Patch 028 opens a new copy of the app with `--check-for-updates <launcher pid>`. It skips the
/// installer and Wine: Sparkle checks, shows the release notes and installs, then this copy quits.
@MainActor
final class Updater: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    static let flag = "--check-for-updates"
    /// Read once by the next launch (Runner): the updated app syncs the bottle, then opens the launcher.
    static let syncAfterUpdate = "syncAfterUpdate"
    private static var shared: Updater?

    private var controller: SPUStandardUpdaterController?
    private var installing = false

    /// The Wine launcher that asked: it must be gone before the sync can run.
    private let launcher: pid_t? = {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: flag), index + 1 < args.count,
              let pid = pid_t(args[index + 1]), pid > 1, pid != getpid() else { return nil }
        return pid
    }()

    static func run() {
        let updater = Updater()
        shared = updater
        NSApplication.shared.delegate = updater
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.mainMenu = menu()
        NSApplication.shared.run()
    }

    private static func menu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "Quit \(ProcessInfo.processInfo.processName)",
                    action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = app
        let main = NSMenu()
        main.addItem(item)
        return main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if !installing { NSApp.terminate(nil) }
    }

    /// Install and Relaunch: quit the launcher the way its Quit item does, so Wine shuts down
    /// (patch 029) before the new app syncs the bottle. Sparkle waits for the handler.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        installing = true
        UserDefaults.standard.set(true, forKey: Self.syncAfterUpdate)
        guard let launcher, let app = NSRunningApplication(processIdentifier: launcher) else { return false }
        app.terminate()
        Task {
            // The sync stops Wine itself if the launcher does not quit in time.
            for _ in 0..<100 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(200)) }
            installHandler()
        }
        return true
    }
}
