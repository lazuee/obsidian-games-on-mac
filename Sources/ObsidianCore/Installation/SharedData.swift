import Foundation

/// A folder Windows programs use in the prefix whose files are outside the
/// bottle. The prefix only links to it, so removing the engine leaves it alone.
struct SharedFolder {
    /// Where Windows programs find it.
    let windows: URL
    /// Where its files are.
    let mac: URL

    /// The prefix holds the folder itself: nothing has moved it out yet.
    var inPrefix: Bool { windows.exists && !windows.isLink }
    var files: [URL] { inPrefix ? [mac, windows] : [mac] }

    /// A previous installation can have files on either side. Only empty
    /// folders may be discarded; never merge two folders automatically.
    /// `copying` lets the files go to another disk, which can take minutes.
    func moveOut(copying: Bool = true) throws {
        if windows.isLink { return try adoptLink() }
        guard windows.exists else { return }
        guard windows.isDirectory else { throw Failure("Expected a folder at \(windows.path).") }
        try mac.parent.makeDirectory()
        if mac.exists || mac.isLink {
            if Files.removeEmptyDirectory(windows) { return }
            guard Files.removeEmptyDirectory(mac) else {
                throw Failure("There are files in both \(windows.path) and \(mac.path). Keep one folder and move the other away first.")
            }
        }
        guard renamex_np(windows.path, mac.path, UInt32(RENAME_EXCL)) != 0 else { return }
        guard errno == EXDEV, copying else { throw Failure.system("Could not move \(windows.path) to \(mac.path)") }
        try Files.fm.moveItem(at: windows, to: mac)
    }

    /// The user's own link, such as to a game on another disk, goes where the
    /// next prefix finds it too.
    private func adoptLink() throws {
        guard let target = windows.physicalPath, target != mac.physicalPath, !mac.isLink,
              !mac.exists || Files.removeEmptyDirectory(mac) else { return }
        try mac.parent.makeDirectory()
        try Files.fm.createSymbolicLink(at: mac, withDestinationURL: URL(filePath: target))
    }

    /// Moves the folder out if the prefix still holds it, and leaves a link to it.
    func link(copying: Bool = true) throws {
        if windows.isLink, let target = windows.physicalPath, target == mac.physicalPath { return }
        // The link is ready before anything moves, so a failure to make one changes nothing.
        let staged = windows.parent.appending(path: ".\(windows.lastPathComponent).link.\(getpid())")
        try windows.parent.makeDirectory()
        try Files.removeFile(staged)
        try Files.fm.createSymbolicLink(at: staged, withDestinationURL: mac)
        defer { try? Files.removeFile(staged) }
        try moveOut(copying: copying)
        try mac.makeDirectory()
        // An old link is left from a moved support folder or another home path.
        // rename(2) replaces only the link, never what it pointed to, and fails
        // on a folder created meanwhile.
        guard rename(staged.path, windows.path) == 0 else { throw Failure.system("Could not link \(windows.path)") }
    }
}

/// What outlives the engine and its prefix: the launcher's account, the game and the registry.
struct SharedData {
    let locations: Locations
    private static let profile = "Origin Games/Origin Games Launcher"

    /// The launcher's sign-in and settings. It fills data/, which earlier
    /// releases remove whole with the account, so the game has a folder of its own.
    var account: SharedFolder {
        SharedFolder(windows: locations.roaming.appending(path: Self.profile), mac: locations.support.appending(path: "data"))
    }

    var gameRoot: URL { locations.support.appending(path: "game") }

    /// C:\ObsidianGames: the launcher and the game.
    var programs: SharedFolder {
        SharedFolder(windows: locations.prefix.appending(path: "drive_c/ObsidianGames"),
                     mac: gameRoot.appending(path: "ObsidianGames"))
    }

    /// The programs, then what they keep in the user's profile.
    var game: [SharedFolder] {
        [programs] + ["Local/NetEase", "Roaming/CC", "Roaming/Netease", "Roaming/ObsidianGames"].map {
            SharedFolder(windows: locations.roaming.parent.appending(path: $0), mac: gameRoot.appending(path: "AppData/\($0)"))
        }
    }

    var folders: [SharedFolder] { [account] + game }

    /// Outside `gameRoot`, because the engine needs it even after the game is removed.
    var registry: SharedRegistry { registry(in: locations.prefix) }

    func registry(in prefix: URL) -> SharedRegistry {
        SharedRegistry(windows: prefix, mac: locations.support.appending(path: "registry"))
    }

    /// The kept launcher, by the path it has in a linked prefix.
    var launcher: URL? {
        guard !programs.inPrefix, let names = try? Files.fm.contentsOfDirectory(atPath: programs.mac.path) else { return nil }
        return names.sorted().map { "\($0)/\(BundleInfo.launcherProgram)" }
            .first { programs.mac.appending(path: $0).regularFile }
            .map { programs.windows.appending(path: $0) }
    }

    /// Whether there is a game to come back to. One on a disk that isn't connected
    /// shows only as the user's link to it.
    var keepsGame: Bool { launcher != nil || programs.mac.isLink || gameRoot.isLink }

    /// The game's folder, when it isn't one of the shared ones: the launcher can
    /// install the game in any folder of the prefix, and it stays there.
    var gameLeftInBottle: URL? {
        func isInside(_ folder: URL, _ parent: URL) -> Bool { (try? Files.requireOutside(folder, of: parent)) == nil }
        guard let folder = Registry(locations).gameFolder, folder.isDirectory, isInside(folder, locations.bottle),
              !(programs.inPrefix && isInside(folder, programs.windows)) else { return nil }
        return folder
    }

    /// The game also runs from the prefix, so what can't move out yet is no
    /// reason to stop: `explain` gets the reason, and it stays.
    func linkGame(explain: (String) -> Void) {
        for folder in game {
            do { try folder.link(copying: false) }
            catch { explain("\(folder.windows.path) stays in the bottle: \(error.localizedDescription)") }
        }
        do { try registry.link() }
        catch { explain("The registry stays in the bottle: \(error.localizedDescription)") }
    }

    /// Moves what outlives the bottle out of it, or throws when something would be lost with it.
    func preserveBeforeRemoval(keepingGame: Bool) throws {
        // A shell release could be interrupted between its two renames.
        // Don't discard a second prefix.
        try Files.recover(locations.prefix)
        let previous = Files.previous(locations.prefix)
        guard !previous.exists else {
            throw Failure("Back up the previous Wine prefix at \(previous.path) before uninstalling.")
        }
        try Files.requireOutside(locations.downloads, of: locations.bottle)
        // Only the crossover account belongs to this launcher. Don't merge
        // another account's credentials into it or delete them with the prefix.
        for roaming in try locations.roamingProfiles() where roaming.path != locations.roaming.path {
            let other = roaming.appending(path: Self.profile)
            guard other.exists else { continue }
            if let path = other.physicalPath, path == account.windows.physicalPath || path == account.mac.physicalPath { continue }
            if other.isDirectory, try Files.fm.contentsOfDirectory(atPath: other.path).isEmpty { continue }
            throw Failure("Back up the other launcher profile at \(other.path) and move it outside the bottle before uninstalling.")
        }
        for folder in keepingGame ? folders : [account] {
            try folder.moveOut()
            try Files.requireOutside(folder.mac, of: locations.bottle)
        }
        guard keepingGame else { return }
        if let folder = gameLeftInBottle {
            throw Failure("The game is in \(folder.path) and would be removed with the engine. Copy it somewhere else first, or remove the game files too.")
        }
        try registry.moveOut()
    }

    /// Linking makes every folder, used or not. Once the bottle is gone, the empty ones
    /// have no purpose, and neither has the registry without a game.
    func removeUnused() throws {
        for folder in folders { Files.removeEmptyDirectory(folder.mac) }
        for name in ["AppData/Local", "AppData/Roaming", "AppData"] { Files.removeEmptyDirectory(gameRoot.appending(path: name)) }
        Files.removeEmptyDirectory(gameRoot)
        if !gameRoot.exists, !gameRoot.isLink, registry.mac.exists { try Files.fm.removeItem(at: registry.mac) }
    }
}
