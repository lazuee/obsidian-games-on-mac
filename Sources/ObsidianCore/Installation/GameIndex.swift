import Foundation

/// The launcher's installs.json: the game's version and a hash of each of its
/// files, so the launcher treats the client as installed instead of
/// downloading it again. Other games share the file.
struct GameIndex {
    struct Entry: Encodable {
        let version: String
        let executable = "x64/ros64.exe"
        var files: [String: String] = [:]
        var bytes: Int64 = 0
    }

    /// How long the launcher may keep downloading the client before the
    /// index gives up, and how time passes while it waits.
    struct Patience {
        var limit: TimeInterval = 1800
        var interval: TimeInterval = 5
        var now: () -> Date = Date.init
        var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    }

    let locations: Locations
    let report: Reporter
    var patience = Patience()

    private func downloading(_ root: URL) -> Bool {
        let partial = root.appending(path: ".partial")
        guard partial.isDirectory, let items = Files.fm.enumerator(at: partial, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return false }
        var hasPartialFiles = false
        for case let file as URL in items {
            hasPartialFiles = true
            if file.pathExtension == "chunks",
               let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               patience.now().timeIntervalSince(date) < 120 { return true }
        }
        guard hasPartialFiles, let files = Files.fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        else { return false }
        for case let file as URL in files {
            if file.lastPathComponent == ".partial" { files.skipDescendants() }
            else if file.regularFileTarget != nil { return false }
        }
        return true
    }

    /// False when the launcher still downloads the client after the limit.
    private func waitForDownload(_ root: URL) -> Bool {
        let deadline = patience.now().addingTimeInterval(patience.limit)
        guard downloading(root) else { return true }
        report.step("Waiting for the game download to finish")
        repeat {
            guard patience.now() < deadline else { return false }
            patience.sleep(patience.interval)
        } while downloading(root)
        return true
    }

    /// Indexes the client in `root`, which may be a link. Warns instead of
    /// writing when there is no version, no file or no single user profile,
    /// and leaves a profile's index it can't merge into alone.
    func write(root: URL, version: String?) throws {
        guard let version, !version.isEmpty else {
            report.warn("The game registry has no version; installs.json was not written.")
            return
        }
        guard !version.contains("/") else { throw Failure("Invalid version in the game registry.") }
        // Foundation won't enumerate a linked root. Use the same physical
        // path as the enumerator so index keys stay relative to the client.
        guard let path = root.physicalPath else { throw Failure("Cannot read \(root.path).") }
        let root = URL(filePath: path)
        guard waitForDownload(root) else {
            report.warn("The download is still in progress; installs.json was not written.")
            return
        }
        report.step("Hashing the game's files (a minute)")
        var entry = Entry(version: version)
        var error: Error?
        guard let items = Files.fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], errorHandler: { _, e in
            error = e
            return false
        }) else { throw Failure("Cannot read \(root.path).") }
        for case let file as URL in items {
            let name = file.lastPathComponent
            if name == ".partial" { items.skipDescendants(); continue }
            guard name != "unins000.exe", name != "unins000.dat", let target = file.regularFileTarget else { continue }
            entry.files[file.relative(to: root)] = try Files.sha256(target)
            entry.bytes += target.size
        }
        if let error { throw error }
        guard !entry.files.isEmpty else {
            report.warn("No game files found; installs.json was not written.")
            return
        }
        let cache = locations.cache.appending(path: "installs-\(version).json")
        try locations.cache.makeDirectory()
        var data = try JSONEncoder().encode(["ros-origin": entry])
        try data.write(to: cache, options: .atomic)
        guard let roaming = profile() else {
            report.warn("Could not identify the Wine user profile; installs.json remains in the cache.")
            return
        }
        let index = roaming.appending(path: "ObsidianGames/installs.json")
        // Other games share this file. Never discard their entries or
        // replace a custom link or an index we can't read.
        if index.exists || index.isLink {
            guard index.regularFile, let previous = try? Data(contentsOf: index),
                  var games = try? JSONSerialization.jsonObject(with: previous) as? [String: Any] else {
                report.warn("Left \(index.path) unchanged. The new game index is in \(cache.path).")
                return
            }
            if games.keys.contains(where: { $0 != "ros-origin" }) {
                games["ros-origin"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry))
                data = try JSONSerialization.data(withJSONObject: games)
            }
        }
        try Files.publishFile(index, mode: index.permissions ?? 0o644) { tmp in
            try data.write(to: tmp, options: .withoutOverwriting)
        }
    }

    private func profile() -> URL? {
        if locations.roaming.isDirectory { return locations.roaming }
        // Older prefixes can have another user name. Don't guess between
        // accounts or write a private index to the Public profile.
        let candidates = ((try? locations.roamingProfiles()) ?? []).filter {
            let user = $0.parent.parent.lastPathComponent.lowercased()
            return !user.hasPrefix(".") && !["public", "default", "default user", "all users"].contains(user)
        }
        return candidates.count == 1 ? candidates[0] : nil
    }
}
