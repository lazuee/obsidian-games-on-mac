import Foundation

/// Where one user's install lives. Everything derives from a home folder and
/// a few root overrides, so a test can put all of it under a temporary home.
/// macOS keeps the user cache elsewhere, so the caller names that one.
package struct Locations: Sendable, Equatable {
    package let home: URL
    package let support: URL
    package let logs: URL
    package let cache: URL
    package let downloads: URL
    /// The game's folder, shared by every engine's prefix as C:\\ObsidianGames.
    /// Patch 027 reads it from OG_GAME_DIR.
    package let game: URL
    /// The folder `getconf DARWIN_USER_CACHE_DIR` prints, where Metal keeps
    /// the game's shader cache. Other apps share it.
    package let userCache: URL?

    /// The prefix is the one of the engine `engines` picks for these locations,
    /// as config.conf chooses it; an Installer binds its own with using(_:).
    package init(environment: [String: String], home: URL, userCache: URL?, engines: EngineCatalog = EngineCatalog()) {
        func path(_ key: String, _ fallback: URL) -> URL {
            guard let value = environment[key], !value.isEmpty else { return fallback }
            return URL(filePath: value)
        }
        let name = BundleInfo.appName
        self.home = home
        self.userCache = userCache
        support = path("OG_SUPPORT", home.appending(path: "Library/Application Support/\(name)"))
        logs = path("OG_LOGS", home.appending(path: "Library/Logs/\(name)"))
        cache = path("OG_CACHE", home.appending(path: "Library/Caches/\(name)"))
        downloads = path("OG_DOWNLOADS", cache.appending(path: "downloads"))
        game = path("OG_GAME_DIR", support.appending(path: "data/game"))
        prefixFolder = engines.engine(for: self).prefixFolder
    }

    /// The prefix folder of the engine in use. Set once the paths config.conf needs are.
    private var prefixFolder = ""

    /// These locations with `engine`'s prefix.
    package func using(_ engine: EngineDescriptor) -> Locations {
        var bound = self
        bound.prefixFolder = engine.prefixFolder
        return bound
    }

    /// The overrides that rebuild these locations in a child process, such
    /// as the generated app helpers that Wine starts.
    package var exported: [String: String] {
        ["OG_SUPPORT": support.path, "OG_LOGS": logs.path, "OG_CACHE": cache.path,
         "OG_DOWNLOADS": downloads.path, "OG_GAME_DIR": game.path]
    }

    var config: URL { support.appending(path: "config.conf") }
    var ready: URL { support.appending(path: "ready") }
    var log: URL { logs.appending(path: "install.log") }
    var wineLog: URL { logs.appending(path: "wine.log") }
    package var build: URL { cache.appending(path: "build") }

    var bottle: URL { support.appending(path: "bottle.app") }
    var resources: URL { bottle.appending(path: "Contents/Resources") }
    var writer: URL { HelperRole.bottle.executable(in: bottle) }
    /// Each engine has its own folder, so switching back needs no download.
    func engine(for descriptor: EngineDescriptor) -> EngineLayout {
        let name = descriptor.installFolder ?? "wine-\(descriptor.folder)"
        return EngineLayout(root: resources.appending(path: name), for: descriptor)
    }
    var prefix: URL { resources.appending(path: prefixFolder) }
    /// Every known engine's prefix, for what any of them may hold.
    var prefixes: [URL] { EngineCatalog.known.map { resources.appending(path: $0.prefixFolder) } }
    /// What every engine shares: the launcher account, the game and the registry.
    var data: URL { support.appending(path: "data") }
    var users: URL { prefix.appending(path: "drive_c/users") }
    var roaming: URL { users.appending(path: "crossover/AppData/Roaming") }
    var gameApp: URL { resources.appending(path: "ROS Origin.app") }
    var guardApp: URL { resources.appending(path: "AlphaGuard.app") }
    var launcher: URL { resources.appending(path: "\(BundleInfo.appName).app") }
    var legacyLauncher: URL { resources.appending(path: "\(BundleInfo.appName) Launcher.app") }

    /// How the Sync list names a bottle file: relative to the bottle's
    /// resources when inside them, otherwise relative to the support folder.
    func label(_ file: URL) -> String {
        file.path.hasPrefix(resources.path + "/") ? file.relative(to: resources) : file.relative(to: support)
    }

    // A directory swap discards the old tree. Overrides and symlinks can
    // put normally separate data inside a managed directory.
    func checkReplacement(of directory: URL) throws {
        guard directory.isDirectory else { return }
        let launcherData = LauncherData(locations: self)
        let shared = [data, game, game.appending(path: "RosOrigin")] + SharedData.registry.map { data.appending(path: $0) }
        for item in [support, launcherData.mac, launcherData.windows, downloads] + shared + prefixes {
            try Files.requireOutside(item, of: directory)
        }
    }

    func roamingProfiles() throws -> [URL] {
        guard users.isDirectory else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: users.path)
            .map { users.appending(path: "\($0)/AppData/Roaming") }.filter(\.isDirectory)
    }
}
