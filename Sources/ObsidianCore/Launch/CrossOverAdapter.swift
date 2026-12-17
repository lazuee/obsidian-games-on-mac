import Foundation

/// This launcher has two entry points, not a library of arbitrary programs.
/// Only the engine adapter knows Wine's environment.
enum LaunchPlan: Sendable {
    case setup(executable: URL, log: URL)
    case launcher(executable: URL)
}

struct CrossOverAdapter: Sendable {
    let engine: Engine
    let locations: Locations
    let build: Build
    var layout: EngineLayout { engine.layout }

    static func environment(prefix: URL, in locations: Locations,
                            inheriting inherited: [String: String]) -> [String: String] {
        var values = inherited.filter { !$0.key.hasPrefix("DOTNET_") }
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
        var env = Self.environment(prefix: locations.prefix, in: locations, inheriting: build.environment)
        switch plan {
        case .setup(let exe, let log):
            let args = [exe.path, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/NOCANCEL", "/SP-",
                        #"/DIR=C:\ObsidianGames\RosOrigin"#, "/LOG=Z:\(log.path)"]
            env["WINE_MAC_NO_DOCK"] = "1"
            env["WINE_MAC_NO_MINIMIZE"] = "1"
            env["WINE_MAC_ALWAYS_TOP"] = "1"
            return LaunchCommand(loader: layout.wine, arguments: args, workingDirectory: exe.parent, environment: env,
                                 log: locations.log)
        case .launcher(let exe):
            guard engine.issue == nil, Wine.intelPrefix(locations.prefix) else {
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
}
