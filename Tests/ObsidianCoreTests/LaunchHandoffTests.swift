import Foundation
import Testing
@testable import ObsidianCore

// These helpers always exit. Sample them after exit, not on a timer.
private func launchHelper(_ script: String) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let helper = Build.release(in: root).tool
    try Files.write("""
        #!/bin/bash
        set -euo pipefail
        \(script)
        """, to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
    try await LaunchHandoff(helper: helper).launch { $0.waitUntilExit() }
}

@Test func aRunningHelperOrACleanExitCountsAsTakeover() {
    #expect(LaunchHandoff.tookOver(exitStatus: nil))
    #expect(LaunchHandoff.tookOver(exitStatus: 0))
    #expect(!LaunchHandoff.tookOver(exitStatus: 1))
}

@Test func theHelperGetsOnlyLaunchAndSuccessIgnoresOutput() async throws {
    try await launchHelper("""
        [[ "$#" == 1 && "$1" == "launch" ]]
        echo "startup diagnostic" >&2
        """)
}

@Test func aMissingHelperFailsBeforeTakeover() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    do {
        try await LaunchHandoff(helper: Build.release(in: root).tool).launch()
        Issue.record("A missing helper cannot start.")
    } catch LaunchFailure.couldNotStart(let message) {
        #expect(!message.isEmpty)
    }
}

@Test func helperErrorsKeepTheCLIFormat() {
    let message = "Could not prepare the launcher.\nTry again."
    let encoded = HelperErrorOutput.encode(message)
    #expect(encoded == "@error \(message)")
    #expect(HelperErrorOutput.decode(encoded + "\n") == message)
}

@Test func aFailedLaunchKeepsDiagnosticsFromBothStreams() async {
    let failure = LaunchFailure.reported("Diagnostic\nThe bottle is busy.")
    await #expect(throws: failure) {
        try await launchHelper("""
            echo "Diagnostic" >&2
            echo "@error The bottle is busy."
            exit 1
            """)
    }
    #expect(failure.localizedDescription == "Diagnostic\nThe bottle is busy.")
}

@Test func anUnexplainedEarlyExitPointsToTheWineLog() async {
    await #expect(throws: LaunchFailure.stopped) { try await launchHelper("exit 2") }
    #expect(HelperErrorOutput.decode("  \n\t") == nil)
    #expect(LaunchFailure.stopped.localizedDescription == "The launcher stopped. Collect Logs and check wine.log.")
}
