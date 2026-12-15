import Foundation

/// Check for Updates… (patches/028) opens the new app with this flag after it is installed. The
/// app then syncs the bottle itself and opens the launcher, so the Out of sync window does not show.
/// What cannot be done here is left to that window, which says why.
enum UpdateSync {
    static let flag = "--sync-after-update"
    static var requested: Bool { CommandLine.arguments.contains(flag) }

    /// true when the bottle is in sync afterwards. Wine is closed first, as the Out of sync dialog's
    /// Sync does; this runs before any window exists, so it waits for that.
    static func run() -> Bool {
        let stopped = DispatchSemaphore(value: 0)
        Task.detached {
            await Bottle.stopWine()
            stopped.signal()
        }
        stopped.wait()
        guard !Bottle.wineRunning else { return false }

        if !AppSync.plan(Bottle.status()).engineFiles.isEmpty && !runPatches() { return false }

        let items = AppSync.collect()
        do {
            try AppSync.apply(items.items, bottleIconKeys: items.bottleIconKeys)
        } catch {
            return false
        }
        return AppSync.plan(Bottle.status()).isEmpty
    }

    /// build.sh patches, as the dialog runs it. Its output is left out: a failure opens the dialog,
    /// which runs it again and shows the log.
    private static func runPatches() -> Bool {
        let p = Process()
        Bottle.start("build.sh", ["patches"], p)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}
