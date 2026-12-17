import Foundation

package enum Paths {
    package static let env = ProcessInfo.processInfo.environment
    static let home = path("HOME", FileManager.default.homeDirectoryForCurrentUser)
    private static let name = BundleInfo.appName
    static let support = path("OG_SUPPORT", home.appending(path: "Library/Application Support/\(name)"))
    static let logs = path("OG_LOGS", home.appending(path: "Library/Logs/\(name)"))
    package static let cache = path("OG_CACHE", home.appending(path: "Library/Caches/\(name)"))
    package static let downloads = path("OG_DOWNLOADS", cache.appending(path: "downloads"))
    package static let build = path("OG_BUILD", cache.appending(path: "build"))
    static let log = path("OG_LOGFILE", logs.appending(path: "install.log"))
    static let wineLog = logs.appending(path: "wine.log")
    package static let installedApp = path("OG_APP_INSTALL", URL(filePath: "/Applications/\(name).app"))
    static let config = support.appending(path: "config.conf")
    static let ready = support.appending(path: "ready")
    static let bottle = path("OG_BOTTLE", support.appending(path: "bottle.app"))
    static let resources = path("OG_RESOURCES", bottle.appending(path: "Contents/Resources"))
    static let engine = path("OG_ENGINE", resources.appending(path: "wine"))
    static let prefix = path("OG_PREFIX", resources.appending(path: "prefix"))
    static let game = path("OG_GAME_DIR", prefix.appending(path: "drive_c/ObsidianGames"))
    static let users = prefix.appending(path: "drive_c/users")
    static let roaming = users.appending(path: "crossover/AppData/Roaming")
    static let gameApp = path("OG_GAME_APP", resources.appending(path: "ROS Origin.app"))
    static let guardApp = path("OG_AGC_APP", resources.appending(path: "AlphaGuard.app"))
    static let defaultLauncher = resources.appending(path: "\(name).app")
    static let launcher = path("OG_LAUNCHER_APP", defaultLauncher)
    static let legacyLauncher = resources.appending(path: "\(name) Launcher.app")
    static let layout = EngineLayout(root: engine)
    static let wine = layout.wine
    static let server = layout.server
    static let loader = layout.loader
    static let writer = bottle.appending(path: "Contents/MacOS/bottle")
    static let executable = Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])
    /// The ogctl beside the app's (or a checkout's) executable.
    package static let ogctl = executable.parent.appending(path: "ogctl")
    static let tool = executable.lastPathComponent == "bottle" ? executable : ogctl

    // The app, bottle and generated helpers must work after relocation,
    // without the checkout, SwiftPM resources or an inherited OG_ROOT.
    static let checkout = executable.parent.lastPathComponent != "MacOS" ||
        executable.parent.parent.lastPathComponent != "Contents"
    package static let source: URL = {
        if executable.lastPathComponent == "run" { return resources }
        #if !OG_DISTRIBUTION
        if checkout {
            let root = URL(filePath: #filePath).parent.parent.parent.parent
            return path("OG_ROOT", root)
        }
        #endif
        return executable.parent.parent.appending(path: "Resources")
    }()
    package static let prebuilt = checkout ? path("OG_PREBUILT", source.appending(path: "prebuilt"))
                                           : source.appending(path: "prebuilt")
    package static let patches = path("OG_PATCHES", source.appending(path: "patches"))

    package static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? value("VERSION") ?? "0.0.1"
    package static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        ?? value("BUILD_NUMBER") ?? version

    static let environment: [String: String] = {
        let locations = [
            ("OG_SUPPORT", support), ("OG_LOGS", logs), ("OG_CACHE", cache), ("OG_BOTTLE", bottle),
            ("OG_RESOURCES", resources), ("OG_ENGINE", engine), ("OG_PREFIX", prefix),
            ("OG_GAME_APP", gameApp), ("OG_AGC_APP", guardApp), ("OG_LAUNCHER_APP", launcher),
            ("OG_GAME_DIR", game), ("OG_DOWNLOADS", downloads), ("OG_BUILD", build),
        ]
        return Dictionary(uniqueKeysWithValues: locations.map { ($0, $1.path) })
    }()

    static func roamingProfiles() throws -> [URL] {
        guard users.isDirectory else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: users.path)
            .map { users.appending(path: "\($0)/AppData/Roaming") }.filter(\.isDirectory)
    }

    // A directory swap discards the old tree. Overrides and symlinks can
    // put normally separate data inside a managed directory.
    static func checkReplacement(of directory: URL) throws {
        guard directory.isDirectory else { return }
        for data in [support, prefix, game, game.appending(path: "RosOrigin"), LauncherData.mac, LauncherData.windows, downloads] {
            try Files.requireOutside(data, of: directory)
        }
    }

    /// An environment variable, or nil when it is unset or empty.
    package static func value(_ key: String) -> String? {
        guard let value = env[key], !value.isEmpty else { return nil }
        return value
    }

    package static func path(_ key: String, _ fallback: URL) -> URL {
        value(key).map { URL(filePath: $0) } ?? fallback
    }
}

package extension URL {
    var parent: URL { deletingLastPathComponent() }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var executable: Bool { FileManager.default.isExecutableFile(atPath: path) }
    var isDirectory: Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
    var isLink: Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil }
    var regularFile: Bool { (try? resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }

    // Match the old -f check for read-only inputs, not files we replace.
    var regularFileTarget: URL? {
        if regularFile { return self }
        guard isLink else { return nil }
        let target = resolvingSymlinksInPath()
        return target.regularFile ? target : nil
    }

    var physicalPath: String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    var permissions: Int? { (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? Int }
    var size: Int64 { (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int64 ?? 0 }

    func makeDirectory() throws {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
    }

    func relative(to base: URL) -> String {
        let start = base.path + "/"
        return path.hasPrefix(start) ? String(path.dropFirst(start.count)) : path
    }
}
