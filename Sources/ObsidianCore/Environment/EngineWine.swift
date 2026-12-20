import Foundation

/// The Wine of the bottle's engine: each plan becomes a real process.
struct EngineWine: Wine {
    let engine: Engine
    let locations: Locations
    let build: Build
    var layout: EngineLayout { engine.layout }

    /// What every Wine process of this bottle inherits, for `prefix`.
    private func environment(_ prefix: URL) -> [String: String] {
        var values = build.environment.filter { !$0.key.hasPrefix("DOTNET_") && !$0.key.hasPrefix("WINE_MAC_RUN_") }
        values.merge(locations.exported) { _, new in new }
        // Older releases read OG_ENGINE_MANIFEST; an inherited one stays out of Wine.
        for key in ["WINELOADER", "WINESERVER", "WINEDLLPATH", "DYLD_FALLBACK_LIBRARY_PATH", "WINEARCH",
                    "WINEPRELOADERAPPNAME", "OG_ENGINE_MANIFEST", "WINE_MAC_CUSTOM_MTLD3D", "ARCHPREFERENCE", "WINE_COMPATDB",
                    "WINE_MAC_MTLD3D_WRITER", "WINE_MAC_ENGINES", "WINE_MAC_ENGINE",
                    "WINE_MAC_LAUNCHER_CONFIG", "WINE_MAC_DISCORD_RPC"] {
            values.removeValue(forKey: key)
        }
        values.merge([
            "WINEPREFIX": prefix.path, "WINEDEBUG": "-all", "WINEMSYNC": "1", "WINEDLLOVERRIDES": "mscoree,mshtml=",
            "WINE_MAC_APP_BUNDLE": locations.bottle.path,
        ]) { _, new in new }
        // CrossOver's compatibility database and its universal loader. mach9
        // picks its own Direct3D and has one arch.
        if engine.descriptor.needsRosetta {
            values["WINE_COMPATDB"] = "v=5\nname=obsidian-games;exe=*;dxgi=wined3d"
            values["ARCHPREFERENCE"] = "x86_64"
        } else {
            // Mach9 takes $USER. Match CrossOver's name so both prefixes link
            // the same launcher profile (Locations.roaming).
            values["USER"] = "crossover"
        }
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
            // Open Anyway can bypass bundle sync. Don't run a replaced stand-in.
            let named = locations.launcher.appending(path: "Contents/MacOS/obs_launcher.exe")
            let entries = AppBundles.handoffs(in: locations, build: build, engine: engine.descriptor)
            env.merge(entries) { _, new in new }
            let useBundle = engine.descriptor.appLoader == .copied
                ? engine.descriptor.validLoader(named)
                : entries["WINE_MAC_RUN_" + named.lastPathComponent] == named.path
            let app = useBundle ? locations.launcher : locations.bottle
            let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            try Settings(locations).apply(to: &env, engine: engine.descriptor)
            env.merge([
                "PATH": layout.wine.parent.path + ":" + (env["PATH"] ?? "/usr/bin:/bin"),
                "WINEPRELOADERAPPNAME": info?["CFBundleName"] as? String ?? BundleInfo.appName,
                "WINE_MAC_APP_BUNDLE": app.path,
                "WINE_MAC_LAUNCHER_CONFIG": locations.config.path, "WINE_MAC_LAUNCHER_VERSION": build.version,
                "WINE_MAC_UPDATE_APP": BundleInfo.helper(in: build.installedApp).path,
                "WINE_MAC_CLEAR_DATA_APP": BundleInfo.helper(in: build.installedApp).path,
                "WINE_MAC_QUIT_SERVER": layout.server.path, "WINE_MAC_FORCE_QUIT": "1",
                "WINE_MSGBOX_AUTO_OK": "Are you sure you want to quit the game?",
            ]) { _, new in new }
            // Patch 036: Settings… saves the engine to config.conf for the next start.
            let engines = build.engines.available
            if engines.count > 1 {
                env["WINE_MAC_ENGINES"] = engines.map { "\($0.id)=\($0.choiceTitle)" }.joined(separator: "\n")
                env["WINE_MAC_ENGINE"] = engine.descriptor.id
            }
            return LaunchCommand(loader: useBundle ? named : layout.wine, arguments: [exe.path],
                                 workingDirectory: exe.parent, environment: env, log: locations.wineLog,
                                 launch: WineLog(engine: engine.descriptor, build: build))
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
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: locations.support.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }
}
