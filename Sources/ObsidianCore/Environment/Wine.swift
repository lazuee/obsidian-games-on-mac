import Foundation

/// Every way this bottle starts Wine: named plans, not a library of
/// arbitrary programs, so one place knows each one's environment.
enum LaunchPlan: Sendable {
    case setup(executable: URL, log: URL)
    case launcher(executable: URL)
    /// Creates a prefix when `fresh`, otherwise updates it.
    case boot(prefix: URL, fresh: Bool)
    /// Arguments to Wine's `reg`.
    case registry([String])
}

/// Starts the bottle's Wine processes and reads the host state they depend
/// on. EngineWine runs the engine's binaries; tests stand in a fake.
protocol Wine: Sendable {
    var locations: Locations { get }
    var hasRosetta: Bool { get }
    /// Free space on the support folder's volume, once it exists; nil when unknown.
    var freeBytes: Int64? { get }
    /// Waits for the plan's process and tells whether it succeeded.
    func run(_ plan: LaunchPlan) throws -> Bool
    /// Replaces this process with the plan's.
    func execute(_ plan: LaunchPlan) throws -> Never
    func processes(anywhere: Bool) throws -> [pid_t]
    func signal(_ pid: pid_t, _ signal: Int32)
    /// Runs wineserver with `action` for `prefix`, or the bottle's prefix.
    func server(_ action: String, prefix: URL?)
    func serverRunning() -> Bool
}

extension Wine {
    func processes() throws -> [pid_t] { try processes(anywhere: true) }

    func server(_ action: String) { server(action, prefix: nil) }

    // The server holds writes in memory. Wait before reading user.reg again.
    func flush(_ prefix: URL? = nil) {
        server("-k", prefix: prefix)
        server("-w", prefix: prefix)
    }
}
