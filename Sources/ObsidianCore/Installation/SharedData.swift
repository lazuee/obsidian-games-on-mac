import Foundation

/// A folder Windows programs use in the prefix whose files are outside the
/// bottle. The prefix only links to it, so removing the engine leaves it alone.
struct SharedFolder {
    /// Where Windows programs find it.
    let windows: URL
    /// Where its files are.
    let mac: URL

    // A previous installation can have data on either side. Only empty
    // directories may be discarded; never merge two profiles automatically.
    func moveOut() throws {
        // A link holds no data itself; link() points it at the current folder.
        if windows.isLink { return }
        guard windows.exists else { return }
        guard windows.isDirectory else { throw Failure("Expected a launcher data folder at \(windows.path).") }
        try mac.parent.makeDirectory()
        if mac.exists {
            if Files.removeEmptyDirectory(windows) { return }
            guard Files.removeEmptyDirectory(mac) else {
                throw Failure("Launcher data exists in both \(windows.path) and \(mac.path). Back up and merge the folders first.")
            }
        }
        try Files.fm.moveItem(at: windows, to: mac)
    }

    func link() throws {
        try moveOut()
        try mac.makeDirectory()
        try windows.parent.makeDirectory()
        guard windows.isLink else {
            // symlink(2) fails rather than replacing a profile created during migration.
            return try Files.fm.createSymbolicLink(at: windows, withDestinationURL: mac)
        }
        if let resolved = windows.physicalPath, resolved == mac.physicalPath { return }
        // The link is left from a moved support folder or another home path.
        // rename(2) replaces only the link, never what it pointed to.
        let staged = windows.parent.appending(path: ".data.link.\(getpid())")
        try? Files.removeFile(staged)
        try Files.fm.createSymbolicLink(at: staged, withDestinationURL: mac)
        guard rename(staged.path, windows.path) == 0 else {
            try? Files.removeFile(staged)
            throw Failure("Could not relink launcher data at \(windows.path).")
        }
    }
}

/// What outlives the engine and its prefix: the launcher's account.
struct SharedData {
    let locations: Locations
    private static let profile = "Origin Games/Origin Games Launcher"

    /// The launcher's sign-in and settings.
    var account: SharedFolder {
        SharedFolder(windows: locations.roaming.appending(path: Self.profile), mac: locations.support.appending(path: "data"))
    }

    /// Moves what outlives the bottle out of it, or throws when something would be lost with it.
    func preserveBeforeRemoval() throws {
        // A shell release could be interrupted between its two renames.
        // Don't discard a second prefix.
        try Files.recover(locations.prefix)
        let previous = Files.previous(locations.prefix)
        guard !previous.exists else {
            throw Failure("Back up the previous Wine prefix at \(previous.path) before uninstalling.")
        }
        try Files.requireOutside(account.mac, of: locations.bottle)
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
        try account.moveOut()
    }
}
