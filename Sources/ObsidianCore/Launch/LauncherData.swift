import Foundation

enum LauncherData {
    static let mac = Paths.support.appending(path: "obs_launcher")
    private static let profile = "com.obsidiangames/obs_launcher"
    static let windows = Paths.roaming.appending(path: profile)

    static func preserveBeforeRemoval() throws {
        // A shell release could be interrupted between its two renames.
        // Don't discard a second prefix or migrate from an unrelated override.
        let original = Paths.bottle.appending(path: "Contents/Resources/prefix")
        if original.exists {
            guard let path = original.physicalPath, path == Paths.prefix.physicalPath else {
                throw Failure("The bottle also contains \(original.path). Check OG_PREFIX before uninstalling.")
            }
        }
        try Files.recover(Paths.prefix)
        for prefix in Set([original, Paths.prefix]) {
            let previous = Files.previous(prefix)
            guard !previous.exists else {
                throw Failure("Back up the previous Wine prefix at \(previous.path) before uninstalling.")
            }
        }
        try Files.requireOutside(mac, of: Paths.bottle)
        try Files.requireOutside(Paths.downloads, of: Paths.bottle)
        // Only the crossover account belongs to this launcher. Don't merge
        // another account's credentials into it or delete them with the prefix.
        for roaming in try Paths.roamingProfiles() where roaming.path != Paths.roaming.path {
            let other = roaming.appending(path: profile)
            guard other.exists else { continue }
            if let path = other.physicalPath, path == windows.physicalPath || path == mac.physicalPath { continue }
            if other.isDirectory, try Files.fm.contentsOfDirectory(atPath: other.path).isEmpty { continue }
            throw Failure("Back up the other launcher profile at \(other.path) and move it outside the bottle before uninstalling.")
        }
        try migrate()
    }

    // A previous installation can have data on either side. Only empty
    // directories may be discarded; never merge two profiles automatically.
    private static func migrate() throws {
        // A link holds no data itself; link() points it at the current folder.
        if windows.isLink { return }
        guard windows.exists else { return }
        guard windows.isDirectory else { throw Failure("Expected a launcher data folder at \(windows.path).") }
        try Paths.support.makeDirectory()
        if mac.exists {
            if rmdir(windows.path) == 0 { return }
            guard rmdir(mac.path) == 0 else {
                throw Failure("Launcher data exists in both \(windows.path) and \(mac.path). Back up and merge the folders first.")
            }
        }
        try Files.fm.moveItem(at: windows, to: mac)
    }

    static func link() throws {
        try migrate()
        try mac.makeDirectory()
        try windows.parent.makeDirectory()
        guard windows.isLink else {
            // symlink(2) fails rather than replacing a profile created during migration.
            return try Files.fm.createSymbolicLink(at: windows, withDestinationURL: mac)
        }
        if let resolved = windows.physicalPath, resolved == mac.physicalPath { return }
        // The link is left from a moved support folder or another home path.
        // rename(2) replaces only the link, never what it pointed to.
        let staged = windows.parent.appending(path: ".obs_launcher.link.\(getpid())")
        try? Files.removeFile(staged)
        try Files.fm.createSymbolicLink(at: staged, withDestinationURL: mac)
        guard rename(staged.path, windows.path) == 0 else {
            try? Files.removeFile(staged)
            throw Failure("Could not relink launcher data at \(windows.path).")
        }
    }
}
