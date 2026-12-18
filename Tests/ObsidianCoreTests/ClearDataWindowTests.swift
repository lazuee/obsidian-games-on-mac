import Foundation
import Testing
@testable import ObsidianCore

private func window(_ arguments: [String] = ["app", "--clear-data", "4242"]) -> ClearDataWindow {
    ClearDataWindow(ClearDataRequest(arguments: arguments)!)
}

@Test func onlyTheClearDataFlagAsksToClear() {
    #expect(ClearDataRequest(arguments: ["app"]) == nil)
    #expect(ClearDataRequest(arguments: ["app", "--check-for-updates", "4242"]) == nil)
    #expect(ClearDataRequest(arguments: ["app", "--clear-data", "4242"])?.launcher == 4242)
    for pid in [[], ["1"], ["0"], ["-5"], ["x"], ["\(getpid())"]] {
        let request = ClearDataRequest(arguments: ["app", "--clear-data"] + pid)
        #expect(request != nil && request?.launcher == nil, "pid \(pid)")
    }
}

@Test func nothingIsChosenUntilTheUserChecksIt() {
    var window = window()
    #expect(window.selection.isEmpty && !window.canClear)
    #expect(window.handle(.clear).isEmpty)
    _ = window.handle(.toggle(.logs))
    _ = window.handle(.toggle(.game))
    _ = window.handle(.toggle(.logs))
    #expect(window.selection == [.game])
    #expect(window.canClear)
}

@Test func clearingQuitsTheLauncherFirstThenReopens() {
    var window = window()
    _ = window.handle(.toggle(.caches))
    #expect(window.handle(.clear) == [.closeLauncher(4242)])
    #expect(window.phase == .closing)
    // The choice is locked once the launcher is asked to quit.
    #expect(window.handle(.toggle(.game)).isEmpty && window.handle(.cancel).isEmpty)
    #expect(window.handle(.launcherClosed) == [.perform(.clearData([.caches]))])
    _ = window.handle(.event(.phase("Removing")))
    #expect(window.progress.phase == "Removing")
    #expect(window.handle(.finished) == [.reopen])
    #expect(window.phase == .finished)
}

@Test func withoutALauncherClearingStartsAtOnce() {
    var window = window(["app", "--clear-data"])
    _ = window.handle(.toggle(.logs))
    #expect(window.handle(.clear) == [.perform(.clearData([.logs]))])
}

@Test func aFailureStaysOnScreenUntilTheUserReopensOrQuits() {
    var window = window()
    _ = window.handle(.toggle(.game))
    _ = window.handle(.clear)
    _ = window.handle(.launcherClosed)
    _ = window.handle(.failed("The launcher or a game is running. Quit it, then try again."))
    #expect(window.handle(.finished).isEmpty)
    #expect(window.phase == .failed && window.progress.failed)
    #expect(window.handle(.reopen) == [.reopen])
    _ = window.handle(.reopenFailed)
    #expect(window.progress.problem == "Could not open Obsidian Games. Open it from Applications.")
    #expect(window.handle(.cancel) == [.terminate])
}

@Test func cancellingBeforeClearingLeavesTheLauncherRunning() {
    var window = window()
    _ = window.handle(.toggle(.game))
    #expect(window.handle(.cancel) == [.terminate])
}
