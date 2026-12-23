import AppKit
import ObsidianCore
import Sparkle

/// Patch 027 opens the helper with `--check-for-updates <launcher pid>`. This updates the Obsidian
/// Games app the helper sits in: Sparkle checks, shows the release notes and installs, then the
/// helper quits.
@MainActor
final class Updater: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    private var updater: SPUUpdater?
    private var installing = false
    /// The Wine launcher that asked: it must be gone before the sync can run.
    private let launcher = Flag.checkForUpdates.launcher(in: CommandLine.arguments)

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let app = Helper.hostApp() else { return }
        let driver = SPUStandardUserDriver(hostBundle: app, delegate: nil)
        let updater = SPUUpdater(hostBundle: app, applicationBundle: app, userDriver: driver, delegate: self)
        self.updater = updater
        do { try updater.start() } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        Helper.follow(launcher) {
            for window in NSApp.windows where window.isVisible { window.orderFrontRegardless() }
        }
        NSApp.activate()
        updater.checkForUpdates()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if !installing { NSApp.terminate(nil) }
    }

    /// Install and Relaunch: the launcher and Wine shut down before the new app syncs the bottle.
    /// Sparkle waits for the handler.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        installing = true
        // The relaunched app reads its own defaults, not this helper's.
        UserDefaults(suiteName: BundleInfo.installerID)?.set(true, forKey: BundleInfo.Defaults.syncAfterUpdate)
        // The sync stops Wine itself if the launcher does not quit in time.
        return Helper.quit(launcher) { installHandler() }
    }
}
