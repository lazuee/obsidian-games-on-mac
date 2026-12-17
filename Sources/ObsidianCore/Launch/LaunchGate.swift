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
