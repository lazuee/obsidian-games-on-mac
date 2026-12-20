import Foundation

/// What Clear Data can remove, each a group of files this app created.
package enum DataItem: String, CaseIterable, Comparable, Sendable {
    /// The bottle: engine, Wine prefix and game files.
    case game
    /// The launcher's account and sign-in.
    case profile
    /// config.conf.
    case settings
    /// The engine archive the app downloaded.
    case downloads
    /// Everything else in the app's cache folder, such as compiled shaders.
    case caches
    case logs

    /// What Uninstall removes. The profile survives it, so a reinstall stays signed in.
    package static let uninstall: Set<DataItem> = [.game, .settings]

    package init?(argument: String) { self.init(rawValue: argument) }

    package static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    package var title: String {
        switch self {
        case .game: "Game and Wine engine"
        case .profile: "Launcher account"
        case .settings: "Settings"
        case .downloads: "Downloaded engine"
        case .caches: "Caches"
        case .logs: "Logs"
        }
    }

    package var detail: String {
        switch self {
        case .game: "The engine, the Wine prefix and the game's files. You'll need to install them again."
        case .profile: "Your sign-in and launcher data. You'll need to sign in again."
        case .settings: "The frame limit, HDR and Wine options, and the app's preferences."
        case .downloads: "The Wine engine download. Installing the engine downloads it again."
        case .caches: "Compiled shaders and other caches. They rebuild on their own."
        case .logs: "Install and Wine logs. Collect Logs has nothing to send after this."
        }
    }

    /// The files and folders the item removes, as they exist now.
    package func targets(in locations: Locations) -> [URL] {
        let found: [URL]
        switch self {
        case .game: found = [locations.bottle] + SharedData(locations: locations).files
        case .profile: found = [LauncherData(locations: locations).mac]
        case .settings: found = [locations.config]
        case .downloads: found = Self.ownsDownloads(locations) ? [locations.downloads] : []
        case .caches:
            let keep = locations.downloads.standardizedFileURL.path
            found = ((try? Files.fm.contentsOfDirectory(at: locations.cache, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.standardizedFileURL.path != keep }
                .sorted { $0.path < $1.path }
        case .logs: found = [locations.logs]
        }
        return found.filter { $0.exists || $0.isLink }
    }

    /// Bytes on disk.
    package func size(in locations: Locations) -> Int64 {
        targets(in: locations).reduce(0) { $0 + ShaderCache.size(of: $1) }
    }

    /// OG_DOWNLOADS can name a folder of the user's own, such as ~/Downloads.
    /// Only the default one, inside the app's cache, is the app's to remove.
    static func ownsDownloads(_ locations: Locations) -> Bool {
        locations.downloads.standardizedFileURL.path.hasPrefix(locations.cache.standardizedFileURL.path + "/")
    }
}

extension Installer {
    /// Removes the chosen items. With the bottle kept, the launcher opens as before,
    /// signed out if the profile went.
    func clear(_ items: Set<DataItem>) throws {
        report.send(.phase("Removing"))
        // The launcher writes its profile and logs, and the game reads the caches.
        if locations.bottle.exists { try wine.requireStopped() }
        if items.contains(.game) {
            if locations.bottle.exists {
                try LauncherData(locations: locations).preserveBeforeRemoval()
                report.step("Removing the engine, prefix and game files")
                try Files.fm.removeItem(at: locations.bottle)
            }
            for file in SharedData(locations: locations).files where file.exists || file.isLink {
                try Files.fm.removeItem(at: file)
            }
            try removeLegacyFiles()
            try Files.removeFile(locations.ready)
        }
        if items.contains(.profile) { try removeProfile() }
        for item in [DataItem.settings, .downloads, .caches] where items.contains(item) {
            for target in item.targets(in: locations) {
                report.step("Removing \(target.lastPathComponent)")
                try Files.fm.removeItem(at: target)
            }
        }
        if items.contains(.downloads) && !DataItem.ownsDownloads(locations) && locations.downloads.exists {
            report.warn("Kept \(locations.downloads.path): it isn't in the app's cache folder.")
        }
        rmdir(locations.data.path)
        rmdir(locations.cache.path)
        // Last, and without writing to the log again.
        if items.contains(.logs) && locations.logs.exists {
            report.send(.step("Removing the logs"))
            try Files.fm.removeItem(at: locations.logs)
        }
        rmdir(locations.support.path)
    }

    /// The profile moves out of the prefix the first time the launcher opens, leaving a link.
    /// A kept bottle that predates that move still holds it in the prefix.
    private func removeProfile() throws {
        let data = LauncherData(locations: locations)
        report.step("Removing the launcher account")
        if data.mac.exists || data.mac.isLink { try Files.fm.removeItem(at: data.mac) }
        if data.windows.isDirectory && !data.windows.isLink { try Files.fm.removeItem(at: data.windows) }
    }
}
