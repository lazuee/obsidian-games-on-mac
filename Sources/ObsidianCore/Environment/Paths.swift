import Foundation

/// The app build this process runs from. Like Locations, it is a value the
/// entry points resolve once, so a test can stand in a release or a checkout
/// without reading the process it runs in.
package struct Build: Sendable {
    /// A debug build run from the repository: its prebuilt files can change
    /// under it, and it has no app resources to mirror into the bottle.
    package let checkout: Bool
    /// The app's resources: a bundle's Contents/Resources, or the checkout.
    package let source: URL
    package let prebuilt: URL
    package let patches: URL
    /// The helper copied into the bottle and the game's Wine apps.
    package let tool: URL
    /// The engine this build installs and patches.
    package let engine: EngineDescriptor
    package let version: String
    package let buildNumber: String
    /// The app the launcher's updater replaces.
    package let installedApp: URL
    /// The environment Wine inherits.
    package let environment: [String: String]
}

package enum Paths {
    package static let env = ProcessInfo.processInfo.environment
    private static let userHome = path("HOME", FileManager.default.homeDirectoryForCurrentUser)

    /// The folder `getconf DARWIN_USER_CACHE_DIR` prints. macOS may empty it at any time.
    private static var userCache: URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        return URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self))
    }

    /// This user's Locations, as this process sees them.
    package static let locations = Locations(environment: env, home: userHome, userCache: userCache)

    private static let installedApp = path("OG_APP_INSTALL", URL(filePath: "/Applications/\(BundleInfo.appName).app"))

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
    private static let source = layout.source
    private static let prebuilt = layout.checkout ? path("OG_PREBUILT", source.appending(path: "prebuilt"))
                                                  : source.appending(path: "prebuilt")
    private static let patches = path("OG_PATCHES", source.appending(path: "patches"))

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? value("VERSION") ?? "0.0.1"
    private static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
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
        var bin = executable.parent
        // The Dockless helper app in Contents/Helpers clears data with the app's own files.
        let helpers = bin.parent.parent.parent
        if bin.lastPathComponent == "MacOS", bin.parent.lastPathComponent == "Contents",
           helpers.lastPathComponent == "Helpers", helpers.parent.lastPathComponent == "Contents" {
            bin = helpers.parent.appending(path: "MacOS")
        }
        checkout = bin.lastPathComponent != "MacOS" || bin.parent.lastPathComponent != "Contents"
        ogctl = bin.appending(path: HelperRole.cli.rawValue)
        tool = role == .bottle ? executable : ogctl

        // The generated apps have their own icons but use the bottle's shared resources.
        if role == .shortcut { source = bottleResources() }
        else if checkout, let root = checkoutRoot() { source = root }
        else { source = bin.parent.appending(path: "Resources") }
    }
}
