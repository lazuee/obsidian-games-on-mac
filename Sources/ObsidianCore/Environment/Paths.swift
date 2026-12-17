import Foundation

package enum Paths {
    package static let env = ProcessInfo.processInfo.environment
    package static let userHome = path("HOME", FileManager.default.homeDirectoryForCurrentUser)

    /// The folder `getconf DARWIN_USER_CACHE_DIR` prints. macOS may empty it at any time.
    package static var userCache: URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        return URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self))
    }

    /// This user's Locations, as this process sees them.
    package static let locations = Locations(environment: env, home: userHome, userCache: userCache)

    package static let installedApp = path("OG_APP_INSTALL", URL(filePath: "/Applications/\(BundleInfo.appName).app"))

    private static var checkoutRoot: URL? {
        #if OG_DISTRIBUTION
        return nil
        #else
        return path("OG_ROOT", URL(filePath: #filePath).parent.parent.parent.parent)
        #endif
    }

    // Dispatch follows argv[0], but resources must follow the executable after relocation.
    private static let layout = ExecutableLayout(
        executable: Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0]),
        checkoutRoot: checkoutRoot,
        bottleResources: locations.resources)
    package static let ogctl = layout.ogctl
    package static let source = layout.source
    package static let prebuilt = layout.checkout ? path("OG_PREBUILT", source.appending(path: "prebuilt"))
                                                  : source.appending(path: "prebuilt")
    package static let patches = path("OG_PATCHES", source.appending(path: "patches"))

    package static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? value("VERSION") ?? "0.0.1"
    package static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        ?? value("BUILD_NUMBER") ?? version

    package static let build = Build(checkout: layout.checkout, source: source, prebuilt: prebuilt, patches: patches,
                                     tool: layout.tool, engine: .current, version: version, buildNumber: buildNumber,
                                     installedApp: installedApp, environment: env)

    /// An environment variable, or nil when it is unset or empty.
    package static func value(_ key: String) -> String? {
        guard let value = env[key], !value.isEmpty else { return nil }
        return value
    }

    package static func path(_ key: String, _ fallback: URL) -> URL {
        value(key).map { URL(filePath: $0) } ?? fallback
    }
}

struct ExecutableLayout {
    let checkout: Bool
    let ogctl, tool, source: URL

    init(executable: URL, checkoutRoot: @autoclosure () -> URL?, bottleResources: @autoclosure () -> URL) {
        let role = HelperRole(executable: executable)
        let bin = executable.parent
        checkout = bin.lastPathComponent != "MacOS" || bin.parent.lastPathComponent != "Contents"
        ogctl = bin.appending(path: HelperRole.cli.rawValue)
        tool = role == .bottle ? executable : ogctl

        // The generated apps have their own icons but use the bottle's shared resources.
        if role == .shortcut { source = bottleResources() }
        else if checkout, let root = checkoutRoot() { source = root }
        else { source = bin.parent.appending(path: "Resources") }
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
