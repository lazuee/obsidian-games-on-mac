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
