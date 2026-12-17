/// The installer shows launch errors separately from the progress of an action.
package struct InstallerFeedback: Sendable {
    package var progress = InstallProgress()
    package private(set) var launchFailure: String

    package init(lastLaunchFailure: String = "") {
        launchFailure = lastLaunchFailure
    }

    package mutating func clearLaunchFailure() {
        launchFailure = ""
    }

    /// Direct startup and a retry from the installer share one notice. Before
    /// status is known and in the Sync window, only the progress box is visible.
    package mutating func failToOpen(_ message: String, status: EngineStatus?) {
        if let status, !status.needsSync {
            launchFailure = message
        } else {
            launchFailure = ""
            progress.fail(message)
        }
    }
}
