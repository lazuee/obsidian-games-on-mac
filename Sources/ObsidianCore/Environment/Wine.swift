import Foundation

enum Wine {
    @discardableResult
    static func run(_ args: [String], prefix: URL = Paths.prefix, extra: [String: String] = [:]) throws -> Bool {
        let env = CrossOverAdapter.environment(prefix: prefix).merging(extra) { _, new in new }
        return try ProcessRunner.run(Paths.wine.path, args, environment: env, log: Paths.log, requireSuccess: false) == 0
    }

    static func server(_ action: String, prefix: URL = Paths.prefix) {
        guard Paths.server.executable else { return }
        _ = try? ProcessRunner.run(Paths.server.path, [action], environment: CrossOverAdapter.environment(prefix: prefix))
    }

    // The server holds writes in memory. Wait before reading user.reg again.
    static func flush(_ prefix: URL = Paths.prefix) {
        server("-k", prefix: prefix)
        server("-w", prefix: prefix)
    }

    /// With `anywhere`, a root anywhere in the command counts, which also
    /// catches a wrapped or re-exec'd Wine. Use that only to decide whether
    /// Wine is running. Signal only processes whose executable is under a root.
    static func processes(anywhere: Bool = true) throws -> [pid_t] {
        // Wine may start wineserver using the physical path, even when the
        // launcher was invoked through an alias such as /tmp -> /private/tmp.
        var roots = [Paths.engine, Paths.gameApp, Paths.guardApp, Paths.launcher]
        if AppBundles.ownsLegacyLauncher { roots.append(Paths.legacyLauncher) }
        // stop() may signal matches. Never expand a replaced bundle to
        // another application's directory.
        let physical = roots.filter { !$0.isLink }.compactMap(\.physicalPath)
        let output = try ProcessRunner.capture("/bin/ps", ["-axww", "-o", "pid=,command="])
        return matches(in: output, under: roots.map(\.path) + physical, anywhere: anywhere)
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
    static func serverRunning(prefix: URL = Paths.prefix) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: prefix.path),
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
    static func requireStopped() throws {
        guard try waitForExit(checks: 50) else {
            throw Failure("The launcher or a game is running. Quit it, then try again.")
        }
    }

    static func stop() throws {
        server("-k")
        for signal in [SIGTERM, SIGKILL] {
            for pid in try processes(anywhere: false) { kill(pid, signal) }
            if try waitForExit(checks: 20) { return }
        }
        try requireStopped()
    }

    // wineserver lingers a few seconds after the launcher quits.
    private static func waitForExit(checks: Int) throws -> Bool {
        for _ in 0..<checks {
            if try processes().isEmpty { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    static var hasRosetta: Bool { (try? ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"])) == 0 }

    static func checkHost(mebibytes: Int) throws {
        guard hasRosetta else {
            throw Failure("Rosetta is not installed. Run in Terminal: softwareupdate --install-rosetta --agree-to-license")
        }
        try requireStopped()
        try Paths.support.makeDirectory()
        try Paths.cache.makeDirectory()
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: Paths.support.path)
        if let available = attributes[.systemFreeSize] as? NSNumber, available.int64Value < mebibytes * 1_048_576 {
            throw Failure("Not enough free disk space (needs about \(mebibytes) MB).")
        }
    }

    // Both ARM64 and Intel prefixes can say win64. Check the PE signature,
    // COFF machine and DLL flag of the actual kernel instead.
    static func intelPrefix(_ prefix: URL = Paths.prefix) -> Bool {
        let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        guard let pe = try? PEFile(url: kernel) else { return false }
        return pe.machine == .x64 && pe.is64Bit && pe.isDLL
    }

    static func recoverBottle() throws {
        try Files.recover(Paths.engine)
        try Files.recover(Paths.prefix)
        guard Paths.prefix.exists else { return }
        if Paths.prefix.appending(path: "drive_c").isDirectory {
            guard intelPrefix() else {
                throw Failure("This engine needs an x86_64 Wine prefix. Keep the existing bottle and use a separate one.")
            }
        } else if try !FileManager.default.contentsOfDirectory(atPath: Paths.prefix.path).isEmpty {
            throw Failure("The existing prefix has no drive_c. Back up and move \(Paths.prefix.path) first.")
        }
    }
}
