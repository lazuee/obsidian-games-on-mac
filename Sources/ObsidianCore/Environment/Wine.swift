import Foundation

struct Wine: Sendable {
    let locations: Locations
    let build: Build

    @discardableResult
    func run(_ args: [String], prefix: URL? = nil, extra: [String: String] = [:]) throws -> Bool {
        let env = environment(prefix).merging(extra) { _, new in new }
        return try ProcessRunner.run(locations.engine.wine.path, args, environment: env, log: locations.log,
                                     requireSuccess: false) == 0
    }

    func server(_ action: String, prefix: URL? = nil) {
        let server = locations.engine.server
        guard server.executable else { return }
        _ = try? ProcessRunner.run(server.path, [action],
                                   environment: environment(prefix))
    }

    private func environment(_ prefix: URL?) -> [String: String] {
        CrossOverAdapter.environment(prefix: prefix ?? locations.prefix, in: locations, inheriting: build.environment)
    }

    // The server holds writes in memory. Wait before reading user.reg again.
    func flush(_ prefix: URL? = nil) {
        server("-k", prefix: prefix)
        server("-w", prefix: prefix)
    }

    /// With `anywhere`, a root anywhere in the command counts, which also
    /// catches a wrapped or re-exec'd Wine. Use that only to decide whether
    /// Wine is running. Signal only processes whose executable is under a root.
    func processes(anywhere: Bool = true) throws -> [pid_t] {
        // Wine may start wineserver using the physical path, even when the
        // launcher was invoked through an alias such as /tmp -> /private/tmp.
        var roots = [locations.engine.root, locations.gameApp, locations.guardApp, locations.launcher]
        if AppBundles.ownsLegacyLauncher(in: locations) { roots.append(locations.legacyLauncher) }
        // stop() may signal matches. Never expand a replaced bundle to
        // another application's directory.
        let physical = roots.filter { !$0.isLink }.compactMap(\.physicalPath)
        let output = try ProcessRunner.capture("/bin/ps", ["-axww", "-o", "pid=,command="])
        return Self.matches(in: output, under: roots.map(\.path) + physical, anywhere: anywhere)
    }

    /// The pids in `ps -o pid=,command=` output that run from inside one of
    /// `directories`, leaving out launchd and this process.
    static func matches(in output: String, under directories: [String], anywhere: Bool,
                        excluding own: pid_t = getpid()) -> [pid_t] {
        // The slash keeps a sibling such as wine-old/ from matching wine.
        let roots = Set(directories).map { $0 + "/" }
        return output.split(separator: "\n").compactMap { line in
            let pair = line.split(separator: " ", maxSplits: 1)
            guard pair.count == 2, let pid = pid_t(pair[0]), pid > 1, pid != own else { return nil }
            let command = pair[1].drop(while: { $0 == " " })
            let match = roots.contains { anywhere ? command.contains($0) : command.hasPrefix($0) }
            return match ? pid : nil
        }
    }

    /// Whether this bottle's wineserver runs, for this prefix only. The server
    /// keeps `/tmp/.wine-<uid>/server-<dev>-<inode>/lock` locked (device and
    /// inode of the prefix, in hex). Asking who holds the lock reads nothing
    /// from the server.
    func serverRunning() -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: locations.prefix.path),
              let device = attributes[.systemNumber] as? Int, let inode = attributes[.systemFileNumber] as? Int else { return false }
        let lock = String(format: "/tmp/.wine-%d/server-%llx-%llx/lock", getuid(), UInt64(device), UInt64(inode))
        let fd = open(lock, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var query = flock()
        query.l_type = Int16(F_WRLCK)
        query.l_whence = Int16(SEEK_SET)
        guard fcntl(fd, F_GETLK, &query) == 0 else { return false }
        return query.l_type != Int16(F_UNLCK)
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
            for pid in try processes(anywhere: false) { kill(pid, signal) }
            if try waitForExit(checks: 20) { return }
        }
        try requireStopped()
    }

    // wineserver lingers a few seconds after the launcher quits.
    private func waitForExit(checks: Int) throws -> Bool {
        for _ in 0..<checks {
            if try processes().isEmpty { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    static var hasRosetta: Bool { (try? ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"])) == 0 }

    func checkHost(mebibytes: Int) throws {
        guard Self.hasRosetta else {
            throw Failure("Rosetta is not installed. Run in Terminal: softwareupdate --install-rosetta --agree-to-license")
        }
        try requireStopped()
        try locations.support.makeDirectory()
        try locations.cache.makeDirectory()
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: locations.support.path)
        if let available = attributes[.systemFreeSize] as? NSNumber, available.int64Value < mebibytes * 1_048_576 {
            throw Failure("Not enough free disk space (needs about \(mebibytes) MB).")
        }
    }

    // Both ARM64 and Intel prefixes can say win64. Check the PE signature,
    // COFF machine and DLL flag of the actual kernel instead.
    static func intelPrefix(_ prefix: URL) -> Bool {
        let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        guard let pe = try? PEFile(url: kernel) else { return false }
        return pe.machine == .x64 && pe.is64Bit && pe.isDLL
    }

    func recoverBottle() throws {
        let prefix = locations.prefix
        try Files.recover(locations.engine.root)
        try Files.recover(prefix)
        guard prefix.exists else { return }
        if prefix.appending(path: "drive_c").isDirectory {
            guard Self.intelPrefix(prefix) else {
                throw Failure("This engine needs an x86_64 Wine prefix. Keep the existing bottle and use a separate one.")
            }
        } else if try !FileManager.default.contentsOfDirectory(atPath: prefix.path).isEmpty {
            throw Failure("The existing prefix has no drive_c. Back up and move \(prefix.path) first.")
        }
    }
}
