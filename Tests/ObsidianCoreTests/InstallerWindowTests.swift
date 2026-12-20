import Foundation
import Testing
@testable import ObsidianCore

func windowStatus(game: Bool = true, _ patches: EngineStatus.Patches) -> EngineStatus {
    EngineStatus(id: "test", title: "Test", name: "Test", engine: patches != .engine, game: game, server: false,
                 patches: patches, unpatched: patches == .update ? ["wine/ntdll.dll"] : [])
}

private func opened(_ status: EngineStatus, updated: Bool = false, lastLaunchFailure: String = "")
    -> (InstallerWindow, [InstallerWindow.Effect]) {
    var window = InstallerWindow(lastLaunchFailure: lastLaunchFailure)
    let effects = window.handle(.opened(status, updated: updated, wineRunning: false))
    return (window, effects)
}

@Test func onlyAnUpdateSyncsAsTheWindowOpens() {
    let table: [(EngineStatus, updated: Bool, [InstallerWindow.Effect])] = [
        (windowStatus(.update), true, [.perform(.sync)]),
        (windowStatus(.update), false, []),
        (windowStatus(game: false, .update), true, []),
        (windowStatus(.engine), true, []),
    ]
    for (status, updated, expected) in table {
        #expect(opened(status, updated: updated).1 == expected)
    }
}

@Test func aBusyBottleShowsOneNoticeOnStartupAndRetry() {
    let busy = "The bottle is busy."
    var window = InstallerWindow(lastLaunchFailure: "Previous failure")
    _ = window.handle(.failedToOpen(busy, status: windowStatus(.ok)))
    #expect(window.launchFailure == busy)
    #expect(window.progress == InstallProgress())

    #expect(window.handle(.launch) == [.remember(launchFailure: nil), .handOff])
    #expect(window.launchFailure.isEmpty)
    #expect(window.progress == InstallProgress())

    #expect(window.handle(.launchFailed(busy)) == [.remember(launchFailure: busy)])
    #expect(window.launchFailure == busy)
    #expect(window.progress == InstallProgress())
}

@Test func aLaunchRetryLeavesAnActionFailureAlone() {
    var (window, _) = opened(windowStatus(game: false, .ok), lastLaunchFailure: "Previous failure")
    _ = window.handle(.start(.engine))
    _ = window.handle(.failed("Could not install the engine."))
    _ = window.handle(.finished(.engine, fresh: windowStatus(.ok)))
    _ = window.handle(.launch)
    #expect(window.launchFailure.isEmpty)
    #expect(window.failed && window.progress.phase == "Failed")
    #expect(window.progress.problem == "Could not install the engine.")
}

@Test func aFailureBeforeStatusIsVisibleInTheProgressBox() {
    var window = InstallerWindow()
    _ = window.handle(.failedToOpen("Cannot check the engine.", status: nil))
    #expect(window.failed && window.progress.problem == "Cannot check the engine.")
    #expect(window.launchFailure.isEmpty)
}

@Test func openAnywayKeepsTheSyncFailureVisibleUntilLaunchFails() {
    var (window, _) = opened(windowStatus(.update))
    _ = window.handle(.start(.sync))
    _ = window.handle(.failed("Could not sync."))
    _ = window.handle(.finished(.sync, fresh: windowStatus(.update)))
    _ = window.handle(.launch)
    #expect(window.failed && window.progress.problem == "Could not sync.")

    _ = window.handle(.launchFailed("Could not launch."))
    #expect(window.failed && window.progress.problem == "Could not launch.")
    #expect(window.launchFailure.isEmpty)
}

@Test func aFailedAutomaticLaunchReplacesTheSyncFinishedMessage() {
    var (window, _) = opened(windowStatus(.update), updated: true)
    _ = window.handle(.event(.done("")))
    _ = window.handle(.finished(.sync, fresh: windowStatus(.ok)))
    #expect(window.progress.phase == "Sync finished")
    _ = window.handle(.launchFailed("Could not launch."))
    #expect(window.failed && !window.progress.done)
    #expect(window.progress.phase == "Failed" && window.progress.problem == "Could not launch.")
    #expect(window.launchFailure.isEmpty)
}

@Test func aSyncAnUpdateStartedLaunchesOnlyIfItSucceeds() {
    var (window, _) = opened(windowStatus(.update), updated: true)
    #expect(window.handle(.finished(.sync, fresh: windowStatus(.ok))) == [.remember(launchFailure: nil), .handOff])
    #expect(window.phase == .launching && window.synced)
    #expect(window.progress.step == "Opening Obsidian Games…")
    #expect(window.handle(.handedOff) == [.terminate])
    #expect(window.phase == .launched && window.working)

    (window, _) = opened(windowStatus(.update), updated: true)
    _ = window.handle(.failed("Could not sync."))
    #expect(window.handle(.finished(.sync, fresh: windowStatus(.update))).isEmpty)
    #expect(window.phase == .idle && !window.synced)
    // Only the update's own sync launches: a retry waits for Relaunch.
    _ = window.handle(.start(.sync))
    #expect(window.handle(.finished(.sync, fresh: windowStatus(.ok))).isEmpty)
    #expect(window.synced && window.progress.step == "Relaunch to open Obsidian Games again.")
}

@Test func aSyncTheUserStartedAsksForARelaunch() {
    var window = InstallerWindow()
    _ = window.handle(.opened(windowStatus(.update), updated: false, wineRunning: true))
    #expect(window.handle(.start(.sync)) == [.perform(.sync)])
    #expect(window.handle(.finished(.sync, fresh: windowStatus(.ok))).isEmpty)
    #expect(window.synced && !window.wineRunning && window.phase == .idle)
    #expect(window.progress.phase == "Sync finished")
    // The window stays on the Out of sync screen until the app reopens.
    #expect(window.status?.needsSync == true)
    #expect(window.handle(.relaunch) == [.relaunch])
}

@Test func anActionRefreshesStatusButCollectingLogsDoesNot() {
    var (window, _) = opened(windowStatus(game: false, .engine), lastLaunchFailure: "Old")
    _ = window.handle(.start(.engine))
    #expect(window.installing && !window.showResult)
    _ = window.handle(.finished(.engine, fresh: windowStatus(.ok)))
    #expect(window.status?.ready == true && window.launchFailure.isEmpty && !window.installing)

    #expect(window.handle(.start(.collectLogs)) == [.perform(.collectLogs)])
    #expect(window.busy && !window.installing && window.showResult)
    _ = window.handle(.event(.done("/Users/test/Desktop/logs.zip")))
    let effects = window.handle(.finished(.collectLogs, fresh: windowStatus(game: false, .engine)))
    #expect(effects == [.reveal(URL(filePath: "/Users/test/Desktop/logs.zip"))])
    #expect(window.status?.ready == true && window.showResult)
}

@Test func onlyOneThingRunsAtATime() {
    var (window, _) = opened(windowStatus(game: false, .ok))
    _ = window.handle(.start(.uninstall))
    #expect(window.handle(.start(.collectLogs)).isEmpty)
    #expect(window.handle(.launch).isEmpty)
    #expect(window.handle(.found(URL(filePath: "/Downloads/ROSOrigin-Full-Setup.exe"))).isEmpty)
    #expect(window.setupFile == nil)

    _ = window.handle(.finished(.uninstall, fresh: windowStatus(game: false, .engine)))
    _ = window.handle(.launch)
    #expect(window.handle(.start(.engine)).isEmpty)
}

@Test func aMissingGameLooksForTheDownloadOnce() {
    var (window, _) = opened(windowStatus(game: false, .ok))
    #expect(window.handle(.appeared) == [.findDownload])
    let setup = URL(filePath: "/Downloads/ROSOrigin-Full-Setup.exe")
    #expect(window.handle(.found(setup)) == [.checkSetup(setup)])
    #expect(window.checkingSetup && window.setupFile == setup)
    #expect(window.handle(.appeared).isEmpty)

    // A file chosen while the first was checked wins.
    let chosen = URL(filePath: "/Other/ROSOrigin-Full-Setup.exe")
    _ = window.handle(.picked(chosen))
    _ = window.handle(.setupChecked(setup, problem: "Not the installer."))
    #expect(window.checkingSetup && window.setupProblem == nil)
    _ = window.handle(.setupChecked(chosen, problem: nil))
    #expect(!window.checkingSetup && window.setupFile == chosen)

    (window, _) = opened(windowStatus(.ok))
    #expect(window.handle(.appeared).isEmpty)
    _ = window.handle(.start(.uninstall))
    #expect(window.handle(.finished(.uninstall, fresh: windowStatus(game: false, .engine))) == [.findDownload])
}
