import Foundation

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
