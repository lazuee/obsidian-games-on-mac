import AppKit
import ObsidianCore
import Sparkle

/// Patch 027 opens this app with `--check-for-updates <launcher pid>`. It updates the Obsidian
/// Games app it sits in: Sparkle checks, shows the release notes and installs, then this app quits.
/// The same patch opens it with `--clear-data` instead (ClearDataHelper).
@main
@MainActor
final class Updater: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    private static var shared: Updater?

    private var updater: SPUUpdater?
    private var installing = false
    private var launcherActivation: (any NSObjectProtocol)?

    /// Contents/Helpers/<this>.app inside the app that Sparkle replaces and relaunches.
    private let app = Bundle(url: Bundle.main.bundleURL.deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent())

    /// The Wine launcher that asked: it must be gone before the sync can run.
    private let launcher: pid_t? = {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--check-for-updates"), index + 1 < args.count,
              let pid = pid_t(args[index + 1]), pid > 1, pid != getpid() else { return nil }
        return pid
    }()

    private static var clearing: ClearDataHelper?

    static func main() {
        NSApplication.shared.mainMenu = menu()
        if let request = ClearDataRequest(arguments: CommandLine.arguments) {
            guard ClearDataHelper.claimWindow() else {
                ClearDataHelper.showExistingWindow()
                exit(0)
            }
            let helper = ClearDataHelper(request, app: Bundle.main.bundleURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent())
            clearing = helper
            NSApplication.shared.delegate = helper
        } else {
            let updater = Updater()
            shared = updater
            NSApplication.shared.delegate = updater
        }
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let app, app.bundleIdentifier == BundleInfo.installerID else {
            NSLog("Obsidian Games Helper must run inside Obsidian Games.app.")
            NSApp.terminate(nil)
            return
        }
        let driver = SPUStandardUserDriver(hostBundle: app, delegate: nil)
        let updater = SPUUpdater(hostBundle: app, applicationBundle: app, userDriver: driver, delegate: self)
        self.updater = updater
        do { try updater.start() } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        followLauncher()
        NSApp.activate()
        updater.checkForUpdates()
    }

    /// Without a Dock icon, a Sparkle window behind the launcher could not be brought back.
    /// Keep it above the launcher whenever the launcher comes forward, like a child window.
    private func followLauncher() {
        guard let launcher else { return }
        launcherActivation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier == launcher else { return }
            MainActor.assumeIsolated {
                for window in NSApp.windows where window.isVisible { window.orderFrontRegardless() }
            }
        }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if !installing { NSApp.terminate(nil) }
    }

    /// Install and Relaunch: quit the launcher the way its Quit item does, so Wine shuts down
    /// (patch 029) before the new app syncs the bottle. Sparkle waits for the handler.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        installing = true
        // The relaunched app reads its own defaults, not this helper's.
        UserDefaults(suiteName: BundleInfo.installerID)?.set(true, forKey: BundleInfo.Defaults.syncAfterUpdate)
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
