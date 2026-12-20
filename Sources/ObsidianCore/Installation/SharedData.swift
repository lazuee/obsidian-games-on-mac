import Foundation

/// The game and the registry live in the support folder's data/, and each
/// engine's prefix links them, so switching engines keeps the game, its
/// settings and the launcher's registration.
///
/// Wine's server writes a registry file through a symbolic link in place;
/// only a regular file is replaced with a temporary one. A link whose target
/// is missing would be replaced, so a registry file is linked only once data/
/// holds it.
struct SharedData {
    static let registry = ["system.reg", "user.reg", "userdef.reg"]

    let locations: Locations

    private struct Item {
        let link, shared: URL
        let directory: Bool
    }

    private func items(in prefix: URL) -> [Item] {
        [Item(link: prefix.appending(path: "drive_c/ObsidianGames"), shared: locations.game, directory: true)] +
            Self.registry.map { Item(link: prefix.appending(path: $0), shared: locations.data.appending(path: $0),
                                     directory: false) }
    }

    /// The shared game and registry. An OG_GAME_DIR outside data/ isn't the app's to remove.
    var files: [URL] {
        let game = locations.game.path.hasPrefix(locations.data.path + "/") ? [locations.game] : []
        return game + Self.registry.map { locations.data.appending(path: $0) }
    }

    /// Shared items `prefix` does not link yet.
    func unlinked(in prefix: URL) -> [URL] {
        items(in: prefix).filter { item in
            // Only a file of the prefix's own moves to data/; link(in:) keeps any link until then.
            guard item.shared.exists || item.directory else { return item.link.exists && !item.link.isLink }
            return !Self.links(item.link, to: item.shared)
        }.map(\.link)
    }

    /// Links `prefix` to the shared items. What only the prefix holds moves to
    /// data/ first; an empty game folder or a registry file data/ already has
    /// is set aside, never merged.
    func link(in prefix: URL) throws {
        try LauncherData(locations: locations).moveIntoOwnFolder()
        try locations.data.makeDirectory()
        for item in items(in: prefix) where !Self.links(item.link, to: item.shared) {
            if item.link.isLink {
                guard item.shared.exists || item.directory else { continue }
            } else if item.link.exists {
                try adopt(item)
            }
            if item.directory { try item.shared.makeDirectory() }
            guard item.shared.exists else { continue }
            try item.link.parent.makeDirectory()
            try Self.replaceLink(item.link, to: item.shared)
        }
    }

    private func adopt(_ item: Item) throws {
        guard item.shared.exists || item.shared.isLink else {
            try item.shared.parent.makeDirectory()
            return try Files.fm.moveItem(at: item.link, to: item.shared)
        }
        guard item.shared.exists else { throw Failure("\(item.shared.path) is a link to nothing. Remove it, then try again.") }
        if item.directory {
            guard item.link.isDirectory, rmdir(item.link.path) == 0 else {
                throw Failure("Game files exist in both \(item.link.path) and \(item.shared.path). Keep one and move the other away.")
            }
            return
        }
        // A prefix made before data/ had this file, or Wine stopped before it was linked.
        // A copy that matches loses nothing; any other is kept beside it, never replaced.
        if Files.fm.contentsEqual(atPath: item.link.path, andPath: item.shared.path) {
            return try Files.removeFile(item.link)
        }
        let first = Files.previous(item.link)
        var kept = first, number = 1
        while kept.exists || kept.isLink {
            number += 1
            kept = URL(filePath: "\(first.path)-\(number)")
        }
        try Files.fm.moveItem(at: item.link, to: kept)
    }

    private static func links(_ link: URL, to shared: URL) -> Bool {
        guard link.isLink, let target = link.physicalPath else { return false }
        return target == shared.physicalPath
    }

    // rename(2) swaps only the link, never what an old one pointed to.
    private static func replaceLink(_ link: URL, to shared: URL) throws {
        let staged = link.parent.appending(path: ".\(link.lastPathComponent).link.\(getpid())")
        try? Files.removeFile(staged)
        try Files.fm.createSymbolicLink(at: staged, withDestinationURL: shared)
        guard rename(staged.path, link.path) == 0 else {
            try? Files.removeFile(staged)
            throw Failure("Could not link \(link.path) to \(shared.path).")
        }
    }
}
