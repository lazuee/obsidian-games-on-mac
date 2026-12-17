import Foundation
import Testing
@testable import ObsidianCore

func windowStatus(game: Bool = true, _ patches: EngineStatus.Patches) -> EngineStatus {
    EngineStatus(title: "Test", name: "Test", engine: patches != .engine, game: game, server: false,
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
