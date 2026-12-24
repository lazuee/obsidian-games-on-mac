import Foundation

/// The Wine of the bottle's engine: each plan becomes a real process.
struct EngineWine: Wine {
    let engine: Engine
    let locations: Locations
    let build: Build
    var layout: EngineLayout { engine.layout }

    /// What every Wine process of this bottle inherits, for `prefix`.
    private func environment(_ prefix: URL) -> [String: String] {
        var values = build.environment.filter { !$0.key.hasPrefix("DOTNET_") }
        values.merge(locations.exported) { _, new in new }
        // Older releases read OG_ENGINE_MANIFEST; an inherited one stays out of Wine.
        for key in ["WINELOADER", "WINESERVER", "WINEDLLPATH", "DYLD_FALLBACK_LIBRARY_PATH", "WINEARCH",
                    "OG_ENGINE_MANIFEST", "WINE_MAC_CUSTOM_MTLD3D",
                    "WINE_MAC_LAUNCHER_CONFIG", "WINE_MAC_DISCORD_RPC"] {
            values.removeValue(forKey: key)
        }
        values.merge([
            "WINEPREFIX": prefix.path, "WINEDEBUG": "-all", "WINEMSYNC": "1", "WINEDLLOVERRIDES": "mscoree,mshtml=",
            "WINE_COMPATDB": "v=5\nname=obsidian-games;exe=*;dxgi=wined3d",
            "ARCHPREFERENCE": "x86_64", "WINE_MAC_APP_BUNDLE": locations.bottle.path,
        ]) { _, new in new }
        return values
    }

    func command(for plan: LaunchPlan) throws -> LaunchCommand {
        var env = environment(locations.prefix)
        switch plan {
        case .boot(let prefix, let fresh):
            var booting = environment(prefix)
            if fresh { booting["WINEARCH"] = "win64" }
            return LaunchCommand(loader: layout.wine, arguments: ["wineboot", fresh ? "--init" : "-u"],
                                 environment: booting, log: locations.log)
        case .registry(let args):
            return LaunchCommand(loader: layout.wine, arguments: ["reg"] + args, environment: env, log: locations.log)
        case .setup(let exe, let log):
            let args = [exe.path, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/NOCANCEL", "/SP-",
                        "/DIR=\(Locations.windowsClient)", "/LOG=Z:\(log.path)"]
            env["WINE_MAC_NO_DOCK"] = "1"
            env["WINE_MAC_NO_MINIMIZE"] = "1"
            env["WINE_MAC_ALWAYS_TOP"] = "1"
            return LaunchCommand(loader: layout.wine, arguments: args, workingDirectory: exe.parent, environment: env,
                                 log: locations.log)
        case .launcher(let exe):
            // Open Anyway can bypass bundle sync. Don't run a replaced stand-in.
            let named = locations.launcher.appending(path: "Contents/MacOS/\(BundleInfo.launcherProgram)")
            let useBundle = engine.descriptor.validLoader(named)
            let app = useBundle ? locations.launcher : locations.bottle
            try Settings(locations).apply(to: &env, engine: engine.descriptor.name)
            env.merge([
                "PATH": layout.wine.parent.path + ":" + (env["PATH"] ?? "/usr/bin:/bin"),
                // The game's folder is a link. Without PWD, Wine resolves it and starts the
                // launcher in Z: instead of C:\ObsidianGames.
                "PWD": exe.parent.path,
                "WINEPRELOADERAPPNAME": BundleInfo.plist(of: app)?["CFBundleName"] as? String ?? BundleInfo.appName,
                "WINE_MAC_APP_BUNDLE": app.path, "WINE_MAC_MTLD3D_WRITER": locations.writer.path,
                "WINE_MAC_LAUNCHER_CONFIG": locations.config.path,
                "WINE_MAC_UPDATE_APP": BundleInfo.helper(in: build.installedApp).path,
                "WINE_MAC_CLEAR_DATA_APP": BundleInfo.helper(in: build.installedApp).path,
                "WINE_MAC_QUIT_SERVER": layout.server.path, "WINE_MAC_FORCE_QUIT": "1",
                "WINE_MSGBOX_AUTO_OK": "Are you sure you want to quit the game?",
            ]) { _, new in new }
            return LaunchCommand(loader: useBundle ? named : layout.wine, arguments: [exe.path],
                                 workingDirectory: exe.parent, environment: env, log: locations.wineLog)
        }
    }

    func run(_ plan: LaunchPlan) throws -> Bool { try command(for: plan).run() }

    func execute(_ plan: LaunchPlan) throws -> Never { try command(for: plan).execute() }

    func server(_ action: String, prefix: URL?) {
        let server = layout.server
        guard server.executable else { return }
        _ = try? ProcessRunner.run(server.path, [action], environment: environment(prefix ?? locations.prefix))
    }

    var hasRosetta: Bool { (try? ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"])) == 0 }

    var freeBytes: Int64? {
        let attributes = try? Files.fm.attributesOfFileSystem(forPath: locations.support.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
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
        guard let attributes = try? Files.fm.attributesOfItem(atPath: locations.prefix.path),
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

    func signal(_ pid: pid_t, _ signal: Int32) { kill(pid, signal) }
}

/// Wine's plans decide how it starts a program. Execution only decides
/// whether to wait for a child or hand it the Mac app's process identity.
struct LaunchCommand: Sendable {
    let loader: URL
    let arguments: [String]
    var workingDirectory: URL?
    let environment: [String: String]
    let log: URL

    func run() throws -> Bool {
        try ProcessRunner.run(loader.path, arguments, environment: environment, log: log,
                              requireSuccess: false, directory: workingDirectory) == 0
    }

    // The launcher must inherit this process's identity. The bottle lock and
    // saved descriptors are close-on-exec, including on the fast launch path.
    func execute() throws -> Never {
        let output = try ProcessRunner.appendHandle(log)
        let stdout = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3)
        let stderr = fcntl(STDERR_FILENO, F_DUPFD_CLOEXEC, 3)
        let cwd = open(".", O_RDONLY | O_CLOEXEC)
        defer {
            if cwd >= 0 { fchdir(cwd); close(cwd) }
            if stdout >= 0 { dup2(stdout, STDOUT_FILENO); close(stdout) }
            if stderr >= 0 { dup2(stderr, STDERR_FILENO); close(stderr) }
        }
        guard workingDirectory.map({ chdir($0.path) == 0 }) ?? true, dup2(output.fileDescriptor, STDOUT_FILENO) >= 0,
              dup2(output.fileDescriptor, STDERR_FILENO) >= 0 else { throw Failure("Could not prepare the launcher.") }
        let argv = ([loader.path] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        execve(loader.path, argv, envp)
        throw Failure.system("Could not launch Wine")
    }
}
