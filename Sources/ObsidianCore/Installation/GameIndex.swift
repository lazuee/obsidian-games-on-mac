import Foundation

/// The launcher's installs.json: the game's version and a hash of each of its
/// files, so the launcher treats the client as installed instead of
/// downloading it again. Other games share the file.
struct GameIndex {
    struct Entry: Encodable {
        let version: String
        let executable: String
        var files: [String: String] = [:]
        var bytes: Int64 = 0
    }

    /// What the launcher last installed into the client folder. Newer
    /// clients start AlphaGuard instead of ros64.exe, and the setup can
    /// leave a manifest from an older or newer version behind.
    struct Manifest: Decodable {
        let slug: String?
        let version: String?
        let executable: String?

        init?(root: URL) {
            guard let data = try? Data(contentsOf: root.appending(path: ".obsidian/manifest.json")),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
                  manifest.slug == nil || manifest.slug == BundleInfo.gameSlug else { return nil }
            self = manifest
        }
    }

    static let defaultExecutable = "x64/\(BundleInfo.gameProgram)"
    /// Not part of the client: the uninstaller, and the launcher's own
    /// state, which it rewrites after every update.
    private static let skipped: Set<String> = ["unins000.exe", "unins000.dat"]
    private static let skippedFolders: Set<String> = [".partial", ".obsidian"]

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
            if file.pathExtension == "chunks", let date = file.modified,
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

    /// The client's executable, relative to `root`: the manifest's when it
    /// describes this version and the file is there, otherwise ros64.exe.
    /// Nil when neither is in `root`, so it is not the client's folder.
    static func executable(in root: URL, manifest: Manifest?, version: String) -> String? {
        var candidates = [defaultExecutable]
        if let manifest, manifest.version == nil || manifest.version == version,
           let named = manifest.executable?.replacingOccurrences(of: "\\", with: "/") {
            candidates.insert(named, at: 0)
        }
        return candidates.first { name in
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !name.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
                  let file = parts.last, !Self.skipped.contains(String(file)),
                  !parts.dropLast().contains(where: { Self.skippedFolders.contains(String($0)) }) else { return false }
            return root.appending(path: name).regularFileTarget != nil
        }
    }

    /// The version of the client in the game's folder, or nil when there is none. The
    /// launcher's index comes first: the setup can leave another version's manifest behind.
    static func installedVersion(in locations: Locations) -> String? {
        let manifest = Manifest(root: locations.client)
        let index = try? JSONSerialization.jsonObject(with: Data(contentsOf: self.index(in: locations.roaming))) as? [String: Any]
        let entry = index?[BundleInfo.gameSlug] as? [String: Any]
        guard let version = entry?["version"] as? String ?? manifest?.version, !version.isEmpty,
              executable(in: locations.client, manifest: manifest, version: version) != nil else { return nil }
        return version
    }

    private static func index(in roaming: URL) -> URL { roaming.appending(path: "ObsidianGames/installs.json") }

    /// Indexes the client in `root`, which may be a link. Warns instead of
    /// writing when there is no version, no client executable or no single
    /// user profile, and leaves a profile's index it can't merge into alone.
    func write(root: URL, version registered: String?) throws {
        // Foundation won't enumerate a linked root. Use the same physical
        // path as the enumerator so index keys stay relative to the client.
        guard let path = root.physicalPath else { throw Failure("Cannot read \(root.path).") }
        let named = root.path
        let root = URL(filePath: path)
        guard waitForDownload(root) else {
            report.warn("The download is still in progress; installs.json was not written.")
            return
        }
        // The launcher may have finished the client while we waited.
        let manifest = Manifest(root: root)
        guard let version = [registered, manifest?.version].compactMap({ $0 }).first(where: { !$0.isEmpty }) else {
            report.warn("The game registry has no version; installs.json was not written.")
            return
        }
        guard !version.contains("/") else { throw Failure("Invalid version in the game registry.") }
        // A wrong install path would index another folder, such as the
        // launcher's, and tell the launcher the game is installed.
        guard let executable = Self.executable(in: root, manifest: manifest, version: version) else {
            report.warn("No game client in \(named); installs.json was not written.")
            return
        }
        report.step("Hashing the game's files (a minute)")
        var entry = Entry(version: version, executable: executable)
        var error: Error?
        guard let items = Files.fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], errorHandler: { _, e in
            error = e
            return false
        }) else { throw Failure("Cannot read \(root.path).") }
        for case let file as URL in items {
            let name = file.lastPathComponent
            if Self.skippedFolders.contains(name) { items.skipDescendants(); continue }
            guard !Self.skipped.contains(name), let target = file.regularFileTarget else { continue }
            entry.files[file.relative(to: root)] = try Files.sha256(target)
            entry.bytes += target.size
        }
        if let error { throw error }
        let cache = locations.cache.appending(path: "installs-\(version).json")
        try locations.cache.makeDirectory()
        var data = try JSONEncoder().encode([BundleInfo.gameSlug: entry])
        try data.write(to: cache, options: .atomic)
        guard let roaming = profile() else {
            report.warn("Could not identify the Wine user profile; installs.json remains in the cache.")
            return
        }
        let index = Self.index(in: roaming)
        // Other games share this file. Never discard their entries or
        // replace a custom link or an index we can't read.
        if index.exists || index.isLink {
            guard index.regularFile, let previous = try? Data(contentsOf: index),
                  var games = try? JSONSerialization.jsonObject(with: previous) as? [String: Any] else {
                report.warn("Left \(index.path) unchanged. The new game index is in \(cache.path).")
                return
            }
            if games.keys.contains(where: { $0 != BundleInfo.gameSlug }) {
                games[BundleInfo.gameSlug] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry))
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
