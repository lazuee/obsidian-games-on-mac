import Testing
@testable import ObsidianCore

private func installed(_ patches: EngineStatus.Patches) -> EngineStatus {
    EngineStatus(title: "Test", name: "Test", engine: true, game: true, server: false,
                 patches: patches, unpatched: [])
}

@Test func aBusyBottleShowsOneNoticeOnStartupAndRetry() {
    let ready = installed(.ok)
    let busy = "The bottle is busy."
    var feedback = InstallerFeedback(lastLaunchFailure: "Previous failure")
    feedback.failToOpen(busy, status: ready)
    #expect(feedback.launchFailure == busy)
    #expect(feedback.progress == InstallProgress())

    feedback.clearLaunchFailure()
    #expect(feedback.launchFailure.isEmpty)
    #expect(feedback.progress == InstallProgress())

    feedback.failToOpen(busy, status: ready)
    #expect(feedback.launchFailure == busy)
    #expect(feedback.progress == InstallProgress())
}

@Test func aLaunchRetryLeavesAnActionFailureAlone() {
    var feedback = InstallerFeedback(lastLaunchFailure: "Previous failure")
    feedback.progress = .starting
    feedback.progress.fail("Could not install the engine.")
    feedback.clearLaunchFailure()
    #expect(feedback.launchFailure.isEmpty)
    #expect(feedback.progress.failed && feedback.progress.phase == "Failed")
    #expect(feedback.progress.problem == "Could not install the engine.")
}

@Test func aFailureBeforeStatusIsVisibleInTheProgressBox() {
    var feedback = InstallerFeedback()
    feedback.failToOpen("Cannot check the engine.", status: nil)
    #expect(feedback.progress.failed && feedback.progress.problem == "Cannot check the engine.")
    #expect(feedback.launchFailure.isEmpty)
}

@Test func openAnywayKeepsTheSyncFailureVisibleUntilLaunchFails() {
    var feedback = InstallerFeedback()
    feedback.progress.fail("Could not sync.")
    feedback.clearLaunchFailure()
    #expect(feedback.progress.failed && feedback.progress.problem == "Could not sync.")

    feedback.failToOpen("Could not launch.", status: installed(.update))
    #expect(feedback.progress.failed && feedback.progress.problem == "Could not launch.")
    #expect(feedback.launchFailure.isEmpty)
}

@Test func aFailedAutomaticLaunchReplacesTheSyncFinishedMessage() {
    var feedback = InstallerFeedback()
    feedback.progress.apply(.done(""))
    feedback.progress.apply(.phase("Sync finished"))
    feedback.failToOpen("Could not launch.", status: installed(.update))
    #expect(feedback.progress.failed && !feedback.progress.done)
    #expect(feedback.progress.phase == "Failed" && feedback.progress.problem == "Could not launch.")
    #expect(feedback.launchFailure.isEmpty)
}
