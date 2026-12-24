import Foundation

/// What Clear Data can remove, each a group of files this app created.
package enum DataItem: String, CaseIterable, Comparable, Sendable {
    /// The bottle: engine and Wine prefix.
    case engine
    /// The launcher, the game and what they keep in the user's profile.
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

    /// What Uninstall removes. The game and the profile survive it, so a reinstall
    /// needs only the engine and stays signed in.
    package static let uninstall: Set<DataItem> = [.engine, .settings]

    package static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    package var title: String {
        switch self {
        case .engine: "Wine engine"
        case .game: "Game files"
        case .profile: "Launcher account"
        case .settings: "Settings"
        case .downloads: "Downloaded engine"
        case .caches: "Caches"
        case .logs: "Logs"
        }
    }

    package var detail: String {
        switch self {
        case .engine: "The engine and the Wine prefix. You can install them again without reinstalling the game."
        case .game: "The launcher, the game and their data. You'll need the game's installer again."
        case .profile: "Your sign-in and launcher data. You'll need to sign in again."
        case .settings: "The frame limit, HDR and Wine options, and the app's preferences."
        case .downloads: "The Wine engine download. Installing the engine downloads it again."
        case .caches: "Compiled shaders and other caches. They rebuild on their own."
        case .logs: "Install and Wine logs. Collect Logs has nothing to send after this."
        }
    }

    /// The files and folders the item removes, as they exist now.
    package func targets(in locations: Locations) -> [URL] {
        let shared = SharedData(locations: locations)
        let found: [URL]
        switch self {
        case .engine: found = [locations.bottle]
        case .game: found = [shared.gameRoot] + shared.game.filter(\.inPrefix).map(\.windows)
        case .profile: found = shared.account.files
        case .settings: found = [locations.config]
        case .downloads: found = Self.ownsDownloads(locations) ? [locations.downloads] : []
        case .caches:
            let keep = locations.downloads.standardizedFileURL.path
            found = locations.cache.children.filter { $0.standardizedFileURL.path != keep }
                .sorted { $0.path < $1.path }
        case .logs: found = [locations.logs]
        }
        return found.filter { $0.exists || $0.isLink }
    }

    /// Bytes on disk.
    package func size(in locations: Locations) -> Int64 {
        let bytes = targets(in: locations).reduce(0) { $0 + ShaderCache.size(of: $1) }
        guard self == .engine else { return bytes }
        // What the bottle still holds of the game and the profile isn't the engine's.
        return SharedData(locations: locations).folders.filter(\.inPrefix).reduce(bytes) { $0 - ShaderCache.size(of: $1.windows) }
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
        let shared = SharedData(locations: locations)
        if items.contains(.game), !items.contains(.engine), let folder = shared.gameLeftInBottle {
            throw Failure("The game is in \(folder.path), which is part of the Wine engine. To remove it, remove the Wine engine too.")
        }
        if items.contains(.engine) {
            if locations.bottle.exists {
                try shared.preserveBeforeRemoval(keepingGame: !items.contains(.game))
                report.step("Removing the Wine engine")
                try Files.fm.removeItem(at: locations.bottle)
            }
            try removeLegacyFiles()
        }
        for item in [DataItem.game, .profile, .settings, .downloads, .caches] where items.contains(item) {
            let targets = item.targets(in: locations)
            if !targets.isEmpty { report.step("Removing the \(item.title.lowercased())") }
            for target in targets { try Files.fm.removeItem(at: target) }
        }
        // The marker stays with a kept game, which then needs only an engine.
        if items.contains(.game) || (items.contains(.engine) && !shared.keepsGame) {
            try Files.removeFile(locations.ready)
        }
        if !locations.bottle.exists { try shared.removeUnused() }
        if items.contains(.downloads) && !DataItem.ownsDownloads(locations) && locations.downloads.exists {
            report.warn("Kept \(locations.downloads.path): it isn't in the app's cache folder.")
        }
        rmdir(locations.cache.path)
        // Last, and without writing to the log again.
        if items.contains(.logs) && locations.logs.exists {
            report.send(.step("Removing the logs"))
            try Files.fm.removeItem(at: locations.logs)
        }
        rmdir(locations.support.path)
    }
}

/// The compiled shaders the game leaves behind. Each is only a cache: once it
/// is gone the game compiles its shaders again, with slower first frames.
package enum ShaderCache {
    /// Metal keeps its cache per main bundle, and the engine's loader embeds
    /// CrossOver's Info.plist, so the game's cache has this name. Bottles of
    /// CrossOver.app itself share it.
    static let metalBundle = "com.codeweavers.CrossOver.wineloader"

    static func entries(in locations: Locations) -> [(name: String, url: URL)] {
        var result = [("mtld3d", locations.client.appending(path: "x64/mtld3d_shaders.bin")),
                      ("d3dcompiler", locations.cache.appending(path: "d3dcompiler"))]
        if let root = locations.userCache { result.append(("Metal", root.appending(path: metalBundle))) }
        return result
    }

    /// One line per cache, for the diagnostics report.
    static func summary(in locations: Locations) -> String {
        entries(in: locations).map { name, url in
            "\(name): \(url.exists ? ByteCountFormatter.string(fromByteCount: size(of: url), countStyle: .file) : "none") (\(url.path))"
        }.joined(separator: "\n")
    }

    /// Bytes on disk (allocated size, so sparse databases count right).
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func allocated(_ file: URL) -> Int64 {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard url.isDirectory, !url.isLink else { return allocated(url) }
        guard let walker = Files.fm.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return walker.reduce(into: Int64(0)) { total, item in
            if let file = item as? URL { total += allocated(file) }
        }
    }

    /// Only with Wine stopped: mtld3d holds its cache file open while the game runs.
    static func clear(in locations: Locations, wine: any Wine, report: Reporter) throws {
        try wine.requireStopped()
        for (name, url) in entries(in: locations) where url.exists || url.isLink {
            report.step("Clearing the \(name) shader cache")
            try Files.fm.removeItem(at: url)
        }
    }
}
