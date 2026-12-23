import Foundation

/// Where a request to start the launcher comes from.
package enum LaunchEntry: Sendable {
    /// The app opening, with the status it read first. Only a ready bottle
    /// launches without a window.
    case appOpen(EngineStatus)
    /// `ogctl launch`, which the window's Launch and Open Anyway also run.
    /// It skips the sync check, so a user can play while out of sync.
    case helper
    /// A generated app such as the game's, which launches like the helper.
    case shortcut
}

/// Every launch path's rule for whether the launcher may start, in one place.
enum LaunchGate {
    /// The launcher to start, or why `entry` may not start it.
    static func verdict(from entry: LaunchEntry, launcher: URL?, engineUsable: Bool) -> Result<URL, Failure> {
        guard let launcher else { return .failure(Failure("The launcher installation is missing.")) }
        guard engineUsable else { return .failure(Failure("The Wine engine or prefix needs repair. Choose Install Engine.")) }
        if case .appOpen(let status) = entry, !status.ready {
            return .failure(Failure("The bottle is not ready. Open Obsidian Games to finish setting it up."))
        }
        return .success(launcher)
    }
}

package enum LaunchFailure: LocalizedError, Equatable {
    case couldNotStart(String)
    case couldNotCheck(String)
    case reported(String)
    case stopped

    package var errorDescription: String? {
        switch self {
        case .couldNotStart(let message), .couldNotCheck(let message), .reported(let message): message
        case .stopped: "The launcher stopped. Collect Logs and check wine.log."
        }
    }
}

/// A visible installer stays open until the helper takes over. A ready app
/// instead becomes Wine itself through Installer.launch(from:).
package struct LaunchHandoff: Sendable {
    private let helper: URL

    package init(helper: URL) { self.helper = helper }

    @concurrent
    package func launch() async throws(LaunchFailure) {
        try await launch { _ in try await Task.sleep(for: .seconds(3)) }
    }

    func launch(wait: (Process) async throws -> Void) async throws(LaunchFailure) {
        let process = Process()
        process.executableURL = helper
        process.arguments = [HelperRole.launchCommand]
        // The helper redirects Wine to wine.log before exec. Only startup
        // diagnostics reach this pipe.
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() }
        catch { throw .couldNotStart(error.localizedDescription) }

        let data: Data
        do {
            try await wait(process)
            let status = process.isRunning ? nil : process.terminationStatus
            guard !Self.tookOver(exitStatus: status) else { return }
            data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        } catch { throw .couldNotCheck(error.localizedDescription) }

        guard let message = HelperErrorOutput.decode(String(decoding: data, as: UTF8.self)) else { throw .stopped }
        throw .reported(message)
    }

    /// A running helper has no exit status yet. Don't wait for Wine to quit.
    static func tookOver(exitStatus: Int32?) -> Bool {
        exitStatus == nil || exitStatus == 0
    }
}
