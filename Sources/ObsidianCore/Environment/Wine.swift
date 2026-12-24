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

    // After the launcher quits, wineserver lingers a few seconds before it
    // exits. Wait that out instead of calling the game still running.
    func requireStopped() throws {
        guard try waitForExit(checks: 50) else {
            throw Failure("The launcher or a game is running. Quit it, then try again.")
        }
    }

    func stop() throws {
        server("-k")
        for signal in [SIGTERM, SIGKILL] {
            for pid in try processes(anywhere: false) { self.signal(pid, signal) }
            if try waitForExit(checks: 20) { return }
        }
        try requireStopped()
    }

    private func waitForExit(checks: Int) throws -> Bool {
        for _ in 0..<checks {
            if try processes().isEmpty { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    func checkHost(mebibytes: Int) throws {
        guard hasRosetta else {
            throw Failure("Rosetta is not installed. Run in Terminal: softwareupdate --install-rosetta --agree-to-license")
        }
        try requireStopped()
        try locations.support.makeDirectory()
        try locations.cache.makeDirectory()
        if let available = freeBytes, available < Int64(mebibytes) * 1_048_576 {
            throw Failure("Not enough free disk space (needs about \(mebibytes) MB).")
        }
    }

    func recoverBottle() throws {
        let prefix = locations.prefix
        try Files.recover(locations.engine.root)
        try Files.recover(prefix)
        guard prefix.exists else { return }
        if prefix.appending(path: "drive_c").isDirectory {
            guard Prefix.isIntel(prefix) else {
                throw Failure("This engine needs an x86_64 Wine prefix. Keep the existing bottle and use a separate one.")
            }
        } else if try !Files.fm.contentsOfDirectory(atPath: prefix.path).isEmpty {
            throw Failure("The existing prefix has no drive_c. Back up and move \(prefix.path) first.")
        }
    }
}

enum Prefix {
    // Both ARM64 and Intel prefixes can say win64. Check the PE signature,
    // COFF machine and DLL flag of the actual kernel instead.
    static func isIntel(_ prefix: URL) -> Bool {
        let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        guard let pe = try? PEFile(url: kernel) else { return false }
        return pe.machine == .x64 && pe.is64Bit && pe.isDLL
    }

    /// Whether Wine can run it as it is. It would start an empty registry without
    /// system.reg, and a 32-bit prefix with a damaged one. It never saves over a damaged
    /// user.reg, so a sync could not take. Install Engine makes new files.
    static func isUsable(_ prefix: URL) -> Bool {
        isIntel(prefix) && ["system.reg", "user.reg"].allSatisfy { SharedRegistry.isValid(prefix.appending(path: $0)) }
    }
}
