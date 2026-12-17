import Foundation

extension Installer {
    func installGame(from file: URL) throws {
        report.send(.phase(BundleInfo.appName))
        try wine.requireStopped()
        try engine.verifyPrebuilt()
        try verifyEngine()
        try Setup.withInstaller(file, in: locations, report: report) { setup in
            report.step("Running the Obsidian Games setup")
            try locations.build.makeDirectory()
            let log = locations.build.appending(path: "game-setup.log")
            try Files.removeFile(log)
            let command = try adapter.command(for: .setup(executable: setup, log: log))
            if try !command.run() {
                report.warn("The setup reported an error; checking what it installed.")
            }
            if let data = try? Data(contentsOf: log) { report.log(String(decoding: data, as: UTF8.self)) }
            wine.server("-w")
        }

        // The setup can return success even after rolling back its files.
        let registry = Registry(locations)
        guard let root = registry.gameFolder, root.isDirectory, let path = root.physicalPath else {
            throw Failure("The setup did not finish: the game client is not on disk.")
        }
        guard registry.launcher != nil else { throw Failure("The setup did not finish: there is no obs_launcher.exe.") }
        report.step("Writing installs.json for the launcher")
        // Foundation won't enumerate a linked root. Use the same physical
        // path as the enumerator so index keys stay relative to the client.
        try GameIndex(locations: locations, report: report).write(root: URL(filePath: path), version: registry.version)
        try configure()
        try verifyEngine()
        try Files.write(build.version + "\n", to: locations.ready)
    }
}

private struct GameIndex {
    struct Entry: Encodable {
        let version: String
        let executable = "x64/ros64.exe"
        var files: [String: String] = [:]
        var bytes: Int64 = 0
    }

    let locations: Locations
    let report: Reporter

    private func downloading(_ root: URL) -> Bool {
        let partial = root.appending(path: ".partial")
        guard partial.isDirectory, let items = Files.fm.enumerator(at: partial, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return false }
        var hasPartialFiles = false
        for case let file as URL in items {
            hasPartialFiles = true
            if file.pathExtension == "chunks",
               let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date.timeIntervalSinceNow > -120 { return true }
        }
        guard hasPartialFiles, let files = Files.fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        else { return false }
        for case let file as URL in files {
            if file.lastPathComponent == ".partial" { files.skipDescendants() }
            else if file.regularFileTarget != nil { return false }
        }
        return true
    }

    func write(root: URL, version: String?) throws {
        guard let version, !version.isEmpty else {
            report.warn("The game registry has no version; installs.json was not written.")
            return
        }
        guard !version.contains("/") else { throw Failure("Invalid version in the game registry.") }
        let deadline = Date().addingTimeInterval(1800)
        var waiting = downloading(root)
        if waiting { report.step("Waiting for the game download to finish") }
        while waiting {
            guard Date() < deadline else {
                report.warn("The download is still in progress; installs.json was not written.")
                return
            }
            Thread.sleep(forTimeInterval: 5)
            waiting = downloading(root)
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
