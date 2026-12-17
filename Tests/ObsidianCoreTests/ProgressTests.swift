import Foundation
import Testing
@testable import ObsidianCore

private func progress(_ events: [InstallEvent], from start: InstallProgress = .starting) -> InstallProgress {
    var progress = start
    events.forEach { progress.apply($0) }
    return progress
}

private let mebibyte: Int64 = 1_048_576

@Test func aDownloadShowsItsShareAndSize() {
    let downloading = progress([.phase("Engine"), .download(5 * mebibyte, 10 * mebibyte)])
    #expect(downloading.fraction == 0.5)
    #expect(downloading.step == "Downloading Wine engine (5 of 10 MB)")
    #expect(progress([.step("Unpacking")], from: downloading).fraction == nil)
}

@Test func aPhaseClearsTheStepAndBar() {
    let next = progress([.download(mebibyte, 2 * mebibyte), .phase("Removing")])
    #expect(next.phase == "Removing" && next.step.isEmpty && next.fraction == nil)
}

@Test func doneComesAfterEveryUpdateAndKeepsTheWarning() {
    let done = progress([.phase("Engine"), .warning("Slow disk"), .download(1, 2), .done("/tmp/logs.zip")])
    #expect(done.done && !done.failed)
    #expect(done.phase == "Done" && done.step == "/tmp/logs.zip" && done.fraction == nil)
    #expect(done.warning == "Slow disk")
}

@Test func failingClearsDoneAndTheStep() {
    var failed = progress([.step("Patching"), .download(1, 2), .done("")])
    failed.fail("Disk full")
    #expect(failed.failed && !failed.done)
    #expect(failed.phase == "Failed" && failed.step.isEmpty && failed.fraction == nil && failed.problem == "Disk full")
}

@Test func aFinishedSyncStaysDone() {
    let synced = progress([.done(""), .phase("Sync finished"), .step("Relaunch to open Obsidian Games again.")])
    #expect(synced.done && synced.phase == "Sync finished" && synced.step == "Relaunch to open Obsidian Games again.")
}

@Test func startingDropsTheLastAction() {
    var last = progress([.warning("Slow disk"), .done("")])
    last.fail("Disk full")
    last = .starting
    #expect(last.phase == "Starting" && last.step.isEmpty && last.warning.isEmpty && !last.done && !last.failed)
}
