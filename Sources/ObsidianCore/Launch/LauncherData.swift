import Foundation

struct LauncherData {
    let locations: Locations
    private static let profile = "Origin Games/Origin Games Launcher"
    var mac: URL { locations.data.appending(path: "launcher") }
    var windows: URL { locations.roaming.appending(path: Self.profile) }

    func preserveBeforeRemoval() throws {
        // A shell release could be interrupted between its two renames.
        // Don't discard a second prefix.
        try Files.recover(locations.prefix)
        let previous = Files.previous(locations.prefix)
        guard !previous.exists else {
            throw Failure("Back up the previous Wine prefix at \(previous.path) before uninstalling.")
        }
        try Files.requireOutside(mac, of: locations.bottle)
        try Files.requireOutside(locations.downloads, of: locations.bottle)
        // Only the crossover account belongs to this launcher. Don't merge
        // another account's credentials into it or delete them with the prefix.
        for roaming in try locations.roamingProfiles() where roaming.path != locations.roaming.path {
            let other = roaming.appending(path: Self.profile)
            guard other.exists else { continue }
            if let path = other.physicalPath, path == windows.physicalPath || path == mac.physicalPath { continue }
            if other.isDirectory, try Files.fm.contentsOfDirectory(atPath: other.path).isEmpty { continue }
            throw Failure("Back up the other launcher profile at \(other.path) and move it outside the bottle before uninstalling.")
        }
        try migrate()
    }

    // A previous installation can have data on either side. Only empty
    // directories may be discarded; never merge two profiles automatically.
    private func migrate() throws {
        try moveIntoOwnFolder()
        // A link holds no data itself; link() points it at the current folder.
        if windows.isLink { return }
        guard windows.exists else { return }
        guard windows.isDirectory else { throw Failure("Expected a launcher data folder at \(windows.path).") }
        try locations.data.makeDirectory()
        if mac.exists {
            if rmdir(windows.path) == 0 { return }
            guard rmdir(mac.path) == 0 else {
                throw Failure("Launcher data exists in both \(windows.path) and \(mac.path). Back up and merge the folders first.")
            }
        }
        try Files.fm.moveItem(at: windows, to: mac)
    }

    /// Older releases kept the account in data/ itself, which now also holds
    /// what the engines share. Moves it into data/launcher, entry by entry, so
    /// an interrupted move resumes. Nothing else writes to data/'s top level.
    func moveIntoOwnFolder() throws {
        let data = locations.data
        guard data.isDirectory, !data.isLink else { return }
        let reserved = Set([mac.lastPathComponent, "game", ".DS_Store"] + SharedData.registry)
        let entries = try Files.fm.contentsOfDirectory(atPath: data.path).filter { !reserved.contains($0) }.sorted()
        guard !entries.isEmpty else { return }
        guard !mac.isLink else { throw Failure("Expected a launcher data folder at \(mac.path).") }
        try mac.makeDirectory()
        for name in entries {
            let target = mac.appending(path: name)
            guard !target.exists, !target.isLink else {
                throw Failure("\(name) exists in both \(data.path) and \(mac.path). Keep one and move the other away.")
            }
            try Files.fm.moveItem(at: data.appending(path: name), to: target)
        }
    }

    func link() throws {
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
        let staged = windows.parent.appending(path: ".data.link.\(getpid())")
        try? Files.removeFile(staged)
        try Files.fm.createSymbolicLink(at: staged, withDestinationURL: mac)
        guard rename(staged.path, windows.path) == 0 else {
            try? Files.removeFile(staged)
            throw Failure("Could not relink launcher data at \(windows.path).")
        }
    }
}
