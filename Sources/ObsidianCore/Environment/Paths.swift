import Foundation

package enum Paths {
    package static let env = ProcessInfo.processInfo.environment
    /// The process's own locations, until every module takes them as a value.
    package static let locations = Locations(environment: env, home: path("HOME", FileManager.default.homeDirectoryForCurrentUser),
                                             userCache: userCache)

    /// The folder `getconf DARWIN_USER_CACHE_DIR` prints. macOS may empty it at any time.
    package static var userCache: URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        return URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self))
    }
    static let home = locations.home
    static let support = locations.support
    static let logs = locations.logs
    package static let cache = locations.cache
    package static let downloads = locations.downloads
    package static let build = locations.build
    static let log = locations.log
    static let wineLog = locations.wineLog
    package static let installedApp = path("OG_APP_INSTALL", URL(filePath: "/Applications/\(BundleInfo.appName).app"))
    static let config = locations.config
    static let ready = locations.ready
    static let bottle = locations.bottle
    static let resources = locations.resources
    static let engine = locations.engine.root
    static let prefix = locations.prefix
    static let game = locations.game
    static let users = locations.users
    static let roaming = locations.roaming
    static let gameApp = locations.gameApp
    static let guardApp = locations.guardApp
    static let defaultLauncher = locations.launcher
    static let launcher = locations.launcher
    static let legacyLauncher = locations.legacyLauncher
    static let layout = locations.engine
    static let wine = layout.wine
    static let server = layout.server
    static let loader = layout.loader
    static let writer = locations.writer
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

    static let environment = locations.exported

    static func roamingProfiles() throws -> [URL] { try locations.roamingProfiles() }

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
