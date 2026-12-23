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
    /// The game's folder in the prefix, a link once SharedData moved it out.
    /// Patch 027 reads it from OG_GAME_DIR.
    package let game: URL
    /// The folder `getconf DARWIN_USER_CACHE_DIR` prints, where Metal keeps
    /// the game's shader cache. Other apps share it.
    package let userCache: URL?
    let bottle, resources, prefix: URL

    package init(environment: [String: String], home: URL, userCache: URL?) {
        func path(_ key: String, _ fallback: URL) -> URL { Paths.path(key, fallback, in: environment) }
        let name = BundleInfo.appName
        self.home = home
        self.userCache = userCache
        support = path("OG_SUPPORT", home.appending(path: "Library/Application Support/\(name)"))
        logs = path("OG_LOGS", home.appending(path: "Library/Logs/\(name)"))
        cache = path("OG_CACHE", home.appending(path: "Library/Caches/\(name)"))
        downloads = path("OG_DOWNLOADS", cache.appending(path: "downloads"))
        bottle = support.appending(path: "bottle.app")
        resources = bottle.appending(path: "Contents/Resources")
        prefix = resources.appending(path: "prefix")
        game = path("OG_GAME_DIR", prefix.appending(path: "drive_c/ObsidianGames"))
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

    /// The game's client, where the setup installs it.
    var client: URL { game.appending(path: "RosOrigin") }
    /// The same folder as the setup and the user see it.
    static let windowsClient = #"C:\ObsidianGames\RosOrigin"#

    var writer: URL { HelperRole.bottle.executable(in: bottle) }
    var engine: EngineLayout { EngineLayout(root: resources.appending(path: "wine")) }
    var users: URL { prefix.appending(path: "drive_c/users") }
    var roaming: URL { users.appending(path: "crossover/AppData/Roaming") }
    var gameApp: URL { resources.appending(path: "ROS Origin.app") }
    var guardApp: URL { resources.appending(path: "\(BundleInfo.guardName).app") }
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
        let shared = SharedData(locations: self).folders.flatMap { [$0.mac, $0.windows] }
        for data in [support, prefix, game, client, downloads] + shared {
            try Files.requireOutside(data, of: directory)
        }
    }

    func roamingProfiles() throws -> [URL] {
        guard users.isDirectory else { return [] }
        return try Files.fm.contentsOfDirectory(atPath: users.path)
            .map { users.appending(path: "\($0)/AppData/Roaming") }.filter(\.isDirectory)
    }
}
