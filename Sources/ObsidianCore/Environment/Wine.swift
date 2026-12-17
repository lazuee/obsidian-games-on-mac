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

/// The bottle's Wine: how it starts, its processes, and the host it needs.
struct Wine: Sendable {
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
                    "OG_ENGINE_MANIFEST", "WINE_MAC_CUSTOM_MTLD3D"] {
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
                                 workingDirectory: nil, environment: booting, log: locations.log)
        case .registry(let args):
            return LaunchCommand(loader: layout.wine, arguments: ["reg"] + args, workingDirectory: nil,
                                 environment: env, log: locations.log)
        case .setup(let exe, let log):
            let args = [exe.path, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/NOCANCEL", "/SP-",
                        #"/DIR=C:\ObsidianGames\RosOrigin"#, "/LOG=Z:\(log.path)"]
            env["WINE_MAC_NO_DOCK"] = "1"
            env["WINE_MAC_NO_MINIMIZE"] = "1"
            env["WINE_MAC_ALWAYS_TOP"] = "1"
            return LaunchCommand(loader: layout.wine, arguments: args, workingDirectory: exe.parent, environment: env,
                                 log: locations.log)
        case .launcher(let exe):
            guard engine.issue == nil, Self.intelPrefix(locations.prefix) else {
                throw Failure("The Wine engine or prefix needs repair. Choose Install Engine.")
            }
            // Open Anyway can bypass bundle sync. Don't run a replaced stand-in.
            let named = locations.launcher.appending(path: "Contents/MacOS/obs_launcher.exe")
            let useBundle = engine.descriptor.validLoader(named)
            let app = useBundle ? locations.launcher : locations.bottle
            let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            try Settings(locations).apply(to: &env, engine: engine.descriptor.name)
            env.merge([
                "PATH": layout.wine.parent.path + ":" + (env["PATH"] ?? "/usr/bin:/bin"),
                "WINEPRELOADERAPPNAME": info?["CFBundleName"] as? String ?? BundleInfo.appName,
                "WINE_MAC_APP_BUNDLE": app.path, "WINE_MAC_MTLD3D_WRITER": locations.writer.path,
                "WINE_MAC_LAUNCHER_CONFIG": locations.config.path, "WINE_MAC_LAUNCHER_VERSION": build.version,
                "WINE_MAC_UPDATE_APP": build.installedApp.path,
                "WINE_MAC_QUIT_SERVER": layout.server.path, "WINE_MAC_FORCE_QUIT": "1",
                "WINE_MSGBOX_AUTO_OK": "Are you sure you want to quit the game?",
            ]) { _, new in new }
            return LaunchCommand(loader: useBundle ? named : layout.wine, arguments: [exe.path],
                                 workingDirectory: exe.parent, environment: env, log: locations.wineLog)
        }
    }

    func server(_ action: String, prefix: URL? = nil) {
        let server = layout.server
        guard server.executable else { return }
        _ = try? ProcessRunner.run(server.path, [action], environment: environment(prefix ?? locations.prefix))
    }

    // The server holds writes in memory. Wait before reading user.reg again.
    func flush(_ prefix: URL? = nil) {
        server("-k", prefix: prefix)
        server("-w", prefix: prefix)
    }
}
