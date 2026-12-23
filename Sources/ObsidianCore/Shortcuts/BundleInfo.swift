import Foundation

/// The names, IDs, URLs and Info.plist values that must agree everywhere. `ogbuild app`
/// writes the app from them, and the app writes the game and helper bundles.
package enum BundleInfo {
    package static let appName = "Obsidian Games"
    package static let gameName = "ROS: Origin"
    /// What the launcher calls the game, in the registry and installs.json.
    static let gameSlug = "ros-origin"
    package static let guardName = "AlphaGuard"
    package static let installerID = "dev.lazuee.ObsidianGamesInstaller"
    package static let bottleID = "dev.lazuee.ObsidianGames.bottle"
    package static let gameID = "dev.lazuee.ROSOrigin"
    package static let guardID = "dev.lazuee.ObsidianGames.AlphaGuard"
    package static let launcherID = "dev.lazuee.ObsidianGames.launcher"
    package static let helperID = "dev.lazuee.ObsidianGames.helper"
    /// Earlier releases named the helper app Updater, with its own preferences.
    package static let oldHelperID = "dev.lazuee.ObsidianGames.updater"
    package static let executable = "ObsidianGames"
    package static let helperExecutable = "ObsidianHelper"
    /// The Windows programs. Wine and its registry settings look them up by these names.
    static let launcherProgram = "obs_launcher.exe"
    static let gameProgram = "ros64.exe"
    static let guardProgram = "agc.exe"

    package static let minimumSystem = "15.0"
    package static let copyright = "Unofficial. Not made, endorsed or supported by Obsidian Games."
    package static let downloadsUsage = "Obsidian Games looks in Downloads for the ROS: Origin installer."
    package static let desktopUsage = "Obsidian Games saves a diagnostic ZIP to your Desktop when you choose Collect Logs."
    package static let microphoneUsage = "Voice chat in ROS: Origin (CCMini) uses the microphone."

    /// Where the game's installer zip comes from.
    static let gameDownload = "https://dl.rosorigin.com/mediafire"
    package static let repository = "lazuee/obsidian-games-on-mac"
    package static let releasesURL = "https://github.com/\(repository)/releases"
    /// Release workflow uploads the appcast to every release; `latest` skips drafts and prereleases.
    package static let feedURL = "\(releasesURL)/latest/download/appcast.xml"
    /// Sparkle accepts only archives signed with the matching private key (the
    /// SPARKLE_ED_PRIVATE_KEY secret of the release workflow).
    package static let updateKey = "tYyunrcCEYGyU1MYgRLWkMzR3+W+xOO5TmdgYuQNAw0="

    /// The old patch 028 updater (v1.0.0, v1.0.1) requests this exact name
    /// from the version tag, without the `.zip` extension.
    package static func releaseZip(version: String) -> String { "Obsidian-Games-\(version)" }

    /// The launcher's Check for Updates… and Clear Data… (patch 027) open this app.
    /// Its Info.plist keeps it out of the Dock from launch on, which the main app cannot do for itself.
    package static func helper(in app: URL) -> URL {
        app.appending(path: "Contents/Helpers/\(appName) Helper.app")
    }

    /// An Info.plist: the keys every bundle has, then the bundle's `own`.
    package static func plist(id: String, name: String, executable: String, icon: Icon? = nil, build: Build,
                              own: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [
            "CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": executable,
            "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0", "CFBundleDevelopmentRegion": "en",
            "CFBundleShortVersionString": build.version, "CFBundleVersion": build.buildNumber,
            "LSArchitecturePriority": ["arm64"], "LSMinimumSystemVersion": minimumSystem,
        ]
        if let icon { result.merge(["CFBundleIconFile": icon.rawValue, "CFBundleIconName": icon.rawValue]) { $1 } }
        return result.merging(own) { $1 }
    }

    package static func data(_ plist: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    /// Writes an app's Info.plist, and the PkgInfo that every app but the bottle has.
    package static func write(_ plist: Data, to app: URL, pkgInfo: Bool = true) throws {
        let contents = app.appending(path: "Contents")
        try contents.makeDirectory()
        try plist.write(to: contents.appending(path: "Info.plist"), options: .atomic)
        if pkgInfo { try Files.write("APPL????", to: contents.appending(path: "PkgInfo")) }
    }

    /// The Info.plist of an app on disk.
    package static func plist(of app: URL) -> [String: Any]? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) as? [String: Any]
    }

    /// The app's UserDefaults keys.
    package enum Defaults {
        package static let lastLaunchFailure = "lastLaunchFailure"
        /// Read once by the next launch: the updated app syncs the bottle, then opens the launcher.
        package static let syncAfterUpdate = "syncAfterUpdate"
    }
}

/// The icons in Sources/ObsidianGames/Resources, which `ogbuild app` compiles.
package enum Icon: String, CaseIterable, Sendable {
    case app = "obsidian-games", game = "ros", alphaGuard = "agc"

    var icns: String { "\(rawValue).icns" }
    package var files: [String] { ["Assets.car", icns] }

    /// The app's own icon sits in its resources. The generated apps' icons each need
    /// a folder there, because every icon compiles to an Assets.car.
    package func folder(in resources: URL) -> URL {
        self == .app ? resources : resources.appending(path: rawValue)
    }
}

/// What the app and its helper app are opened with.
package enum Flag: String {
    /// The launcher's buttons (patch 027), each followed by the launcher's pid.
    case checkForUpdates = "--check-for-updates", clearData = "--clear-data"
    /// The old patch 028 updater (v1.0.0, v1.0.1).
    case syncAfterUpdate = "--sync-after-update"

    package func isSet(in arguments: [String]) -> Bool { arguments.contains(rawValue) }

    /// The launcher that asked, or nil when none did.
    package func launcher(in arguments: [String]) -> pid_t? {
        guard let index = arguments.firstIndex(of: rawValue),
              let pid = arguments.dropFirst(index + 1).first.flatMap({ pid_t($0) }), pid > 1, pid != getpid()
        else { return nil }
        return pid
    }
}
