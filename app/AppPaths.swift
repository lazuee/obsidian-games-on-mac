import Foundation

/// The bottle, the logs and the cache. The one place in the app a ~/Library path is spelled out;
/// scripts/lib.sh resolves the same names the same way. Each can be overridden by the environment
/// (OG_SUPPORT, OG_LOGS, OG_CACHE, ...), which is how a checkout run by hand and the scripts the
/// app runs can point at the same place.
///
/// Everything below is derived from the three roots, relative, and resolved against `resources`:
/// the scripts are started with this directory as their working directory and a relative path, so
/// Wine sees the same file whatever `resources` is (a path through `~` is not one for Wine).
enum AppPaths {
    private static let env = ProcessInfo.processInfo.environment

    // FileManager, not URL.path: a path through `~` is not a prefix of one through /Users/...
    static let support = root("OG_SUPPORT", "Library/Application Support/Obsidian Games")
    static let logs = root("OG_LOGS", "Library/Logs/Obsidian Games")
    static let cache = root("OG_CACHE", "Library/Caches/Obsidian Games")

    /// bottle.app: the app bundle that holds the prefix (the launcher's Dock icon and menu title
    /// come from it).
    static let bottleApp = env["OG_BOTTLE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? support.appendingPathComponent("bottle.app")

    /// The bottle's Resources: the scripts, the prebuilt files, the engine and the prefix.
    static let resources = env["OG_RESOURCES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? bottleApp.appendingPathComponent("Contents/Resources")

    /// ROS Origin.app (made by build.sh): names and icons the ros64.exe process.
    static let gameApp = env["OG_GAME_APP"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? resources.appendingPathComponent("ROS Origin.app")

    /// AlphaGuard.app (made by build.sh): names and icons agc.exe, the game's anti-cheat.
    static let agcApp = env["OG_AGC_APP"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? resources.appendingPathComponent("AlphaGuard.app")

    /// The bottle's Obsidian Games.app runs obs_launcher.exe. The installer has the same
    /// filename, but a different bundle identifier and location.
    static let launcherApp = env["OG_LAUNCHER_APP"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? resources.appendingPathComponent("Obsidian Games.app")

    /// A running launcher may still use the previous path until the next sync.
    static let legacyLauncherApp = resources.appendingPathComponent("Obsidian Games Launcher.app")

    /// The apps build.sh makes next to the prefix, one per exe whose process they name and icon.
    static let exeApps = [gameApp, agcApp, launcherApp]

    /// The launcher's executable inside the prefix.
    static let launcherExe = resources
        .appendingPathComponent("prefix/drive_c/ObsidianGames/Launcher/obs_launcher.exe")

    /// The script in the app's own Resources (it holds the sources; the bottle gets copies).
    static func appScript(_ name: String) -> URL {
        guard let res = Bundle.main.resourceURL else { return resources.appendingPathComponent("scripts/\(name)") }
        return res.appendingPathComponent("scripts/\(name)")
    }

    /// As environment variables for a child process: the roots and the paths derived from them, so
    /// the same tree is addressed whether a path points through `~` or not.
    static var environment: [String: String] {
        [
            "OG_SUPPORT": support.path, "OG_LOGS": logs.path, "OG_CACHE": cache.path,
            "OG_BOTTLE": bottleApp.path, "OG_RESOURCES": resources.path, "OG_GAME_APP": gameApp.path,
            "OG_AGC_APP": agcApp.path, "OG_LAUNCHER_APP": launcherApp.path,
        ]
    }

    private static func root(_ name: String, _ fallback: String) -> URL {
        if let value = env[name] { return URL(fileURLWithPath: value, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fallback)
    }
}