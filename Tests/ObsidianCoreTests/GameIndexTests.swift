import Foundation
import Testing
@testable import ObsidianCore

/// Collects warnings from a game index without data races.
private final class Warnings: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func send(_ event: InstallEvent) { if case .warning(let text) = event { lock.withLock { list.append(text) } } }
    var all: [String] { lock.withLock { list } }
}

/// A game index over a two-file client, under a temporary home.
private func withIndex(_ body: (GameIndex, URL, Warnings) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil)
    let root = locations.game.appending(path: "RosOrigin")
    try Files.write("game", to: root.appending(path: "x64/ros64.exe"))
    try Files.write("data", to: root.appending(path: "data/pak0"))
    try Files.write("uninstaller", to: root.appending(path: "unins000.exe"))
    try Files.write("uninstaller", to: root.appending(path: "unins000.dat"))
    let warnings = Warnings()
    try body(GameIndex(locations: locations, report: Reporter(send: warnings.send, file: locations.log)), root, warnings)
}

private func games(_ index: URL) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
}

private extension GameIndex {
    var index: URL { locations.roaming.appending(path: "ObsidianGames/installs.json") }
}

@Test func theIndexHashesTheClientButNotItsUninstaller() throws {
    try withIndex { index, root, warnings in
        try index.locations.roaming.makeDirectory()
        try index.write(root: root, version: "1.2.3")
        let entry = try #require(try games(index.index)["ros-origin"] as? [String: Any])
        #expect(entry["version"] as? String == "1.2.3")
        #expect(entry["executable"] as? String == "x64/ros64.exe")
        #expect(entry["bytes"] as? Int == 8)
        let files = try #require(entry["files"] as? [String: String])
        let expected = ["x64/ros64.exe": try Files.sha256(root.appending(path: "x64/ros64.exe")),
                        "data/pak0": try Files.sha256(root.appending(path: "data/pak0"))]
        #expect(files == expected)
        let cache = index.locations.cache.appending(path: "installs-1.2.3.json")
        #expect(try Data(contentsOf: cache) == Data(contentsOf: index.index))
        #expect(warnings.all.isEmpty)
    }
}

@Test func theIndexNeedsAVersionAndFiles() throws {
    try withIndex { index, root, warnings in
        try index.write(root: root, version: nil)
        try index.write(root: root, version: "")
        #expect(throws: Failure.self) { try index.write(root: root, version: "../1") }
        let empty = index.locations.home.appending(path: "empty")
        try empty.makeDirectory()
        try index.write(root: empty, version: "1")
        #expect(!index.index.exists && !index.locations.cache.exists)
        #expect(warnings.all == [
            "The game registry has no version; installs.json was not written.",
            "The game registry has no version; installs.json was not written.",
            "No game client in \(empty.path); installs.json was not written.",
        ])
    }
}

private func writeManifest(_ json: String, in root: URL) throws {
    try Files.write(json, to: root.appending(path: ".obsidian/manifest.json"))
}

private func entry(_ index: GameIndex) throws -> [String: Any] {
    try #require(try games(index.index)["ros-origin"] as? [String: Any])
}

@Test func theIndexStartsTheExecutableTheManifestNamesForThisVersion() throws {
    try withIndex { index, root, warnings in
        try index.locations.roaming.makeDirectory()
        try Files.write("guard", to: root.appending(path: "x64/alphaguard/agc.exe"))
        try Files.write("state", to: root.appending(path: ".obsidian/install.json"))
        try writeManifest(#"{"slug": "ros-origin", "version": "2", "executable": "x64\\alphaguard\\agc.exe"}"#, in: root)
        try index.write(root: root, version: "2")
        let current = try entry(index)
        #expect(current["executable"] as? String == "x64/alphaguard/agc.exe")
        // The launcher's own state is not part of the client.
        #expect((current["files"] as? [String: String])?.keys.sorted() == ["data/pak0", "x64/alphaguard/agc.exe", "x64/ros64.exe"])

        // A manifest left from another version, or naming a missing or
        // unsafe file, falls back to ros64.exe.
        for manifest in [#"{"version": "1", "executable": "x64/alphaguard/agc.exe"}"#,
                         #"{"version": "2", "executable": "x64/missing.exe"}"#,
                         #"{"version": "2", "executable": "../RosOrigin/x64/alphaguard/agc.exe"}"#,
                         #"{"slug": "other-game", "version": "2", "executable": "x64/alphaguard/agc.exe"}"#] {
            try writeManifest(manifest, in: root)
            try index.write(root: root, version: "2")
            #expect(try entry(index)["executable"] as? String == "x64/ros64.exe")
        }
        #expect(warnings.all.isEmpty)
    }
}

@Test func theIndexTakesTheManifestVersionWhenTheRegistryHasNone() throws {
    try withIndex { index, root, warnings in
        try index.locations.roaming.makeDirectory()
        try writeManifest(#"{"version": "3"}"#, in: root)
        try index.write(root: root, version: nil)
        #expect(try entry(index)["version"] as? String == "3")
        // The registry wins when both name a version.
        try index.write(root: root, version: "4")
        #expect(try entry(index)["version"] as? String == "4")
        #expect(warnings.all.isEmpty)
    }
}

@Test func theIndexRefusesAnInstallPathWithoutTheClient() throws {
    try withIndex { index, root, warnings in
        try index.locations.roaming.makeDirectory()
        // The parent also holds the launcher; indexing it would list the
        // client one folder too deep.
        try Files.write("launcher", to: root.parent.appending(path: "Launcher/obs_launcher.exe"))
        try index.write(root: root.parent, version: "1")
        #expect(!index.index.exists && !index.locations.cache.exists)
        #expect(warnings.all == ["No game client in \(root.parent.path); installs.json was not written."])
    }
}

@Test func theIndexKeepsOtherGamesEntries() throws {
    try withIndex { index, root, _ in
        try Files.write(#"{"other-game": {"version": "9"}, "ros-origin": {"version": "0"}}"#, to: index.index)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.index.path)
        try index.write(root: root, version: "1")
        let all = try games(index.index)
        #expect((all["other-game"] as? [String: Any])?["version"] as? String == "9")
        #expect((all["ros-origin"] as? [String: Any])?["version"] as? String == "1")
        #expect(index.index.permissions == 0o600)
    }
}

@Test func theIndexLeavesAFileItCannotReadOrALinkAlone() throws {
    try withIndex { index, root, warnings in
        try Files.write("not json", to: index.index)
        try index.write(root: root, version: "1")
        #expect(try String(contentsOf: index.index, encoding: .utf8) == "not json")

        let target = index.locations.home.appending(path: "custom.json")
        try Files.write(#"{"ros-origin": {"version": "0"}}"#, to: target)
        try FileManager.default.removeItem(at: index.index)
        try FileManager.default.createSymbolicLink(at: index.index, withDestinationURL: target)
        try index.write(root: root, version: "1")
        #expect(index.index.isLink)
        #expect(try String(contentsOf: target, encoding: .utf8) == #"{"ros-origin": {"version": "0"}}"#)
        #expect(warnings.all.count == 2 && warnings.all.allSatisfy { $0.hasPrefix("Left ") })
        #expect(index.locations.cache.appending(path: "installs-1.json").regularFile)
    }
}

@Test func theIndexGoesToTheOnlyRealUsersProfile() throws {
    try withIndex { index, root, warnings in
        let users = index.locations.users
        for user in ["Public", "steve"] { try users.appending(path: "\(user)/AppData/Roaming").makeDirectory() }
        try index.write(root: root, version: "1")
        #expect(users.appending(path: "steve/AppData/Roaming/ObsidianGames/installs.json").regularFile)
        #expect(warnings.all.isEmpty)

        // Two accounts: don't guess. The index stays in the cache.
        try users.appending(path: "alex/AppData/Roaming").makeDirectory()
        try index.write(root: root, version: "2")
        #expect(warnings.all == ["Could not identify the Wine user profile; installs.json remains in the cache."])
        #expect(index.locations.cache.appending(path: "installs-2.json").regularFile)
    }
}

/// Time that passes only when the index sleeps.
private final class TestClock {
    var now = Date()
    var onSleep: () -> Void = {}
    var patience: GameIndex.Patience {
        .init(limit: 30, interval: 5, now: { self.now }, sleep: { self.now += $0; self.onSleep() })
    }
}

/// A launcher download in progress: a fresh chunk and no client file yet.
private func startDownload(in root: URL, at clock: TestClock) throws -> URL {
    let client = root.parent.appending(path: "Downloading")
    try FileManager.default.moveItem(at: root, to: client)
    let chunk = root.appending(path: ".partial/ros64.exe.chunks")
    try Files.write("chunk", to: chunk)
    try FileManager.default.setAttributes([.modificationDate: clock.now], ofItemAtPath: chunk.path)
    return client
}

@Test func theIndexWaitsForTheLauncherToFinishDownloading() throws {
    try withIndex { base, root, warnings in
        try base.locations.roaming.makeDirectory()
        let clock = TestClock()
        let start = clock.now
        let client = try startDownload(in: root, at: clock)
        var index = base
        index.patience = clock.patience
        clock.onSleep = {
            guard clock.now.timeIntervalSince(start) >= 10 else { return }
            try? FileManager.default.removeItem(at: root.appending(path: ".partial"))
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.moveItem(at: client, to: root)
        }
        try index.write(root: root, version: "1")
        #expect(clock.now.timeIntervalSince(start) == 10)
        #expect(warnings.all.isEmpty)
        let entry = try #require(try games(index.index)["ros-origin"] as? [String: Any])
        #expect((entry["files"] as? [String: String])?.keys.sorted() == ["data/pak0", "x64/ros64.exe"])
    }
}

@Test func theIndexGivesUpOnADownloadThatOutlastsItsLimit() throws {
    try withIndex { base, root, warnings in
        let clock = TestClock()
        _ = try startDownload(in: root, at: clock)
        var index = base
        index.patience = clock.patience
        // The launcher keeps writing chunks.
        clock.onSleep = {
            try? FileManager.default.setAttributes([.modificationDate: clock.now],
                                                   ofItemAtPath: root.appending(path: ".partial/ros64.exe.chunks").path)
        }
        try index.write(root: root, version: "1")
        #expect(warnings.all == ["The download is still in progress; installs.json was not written."])
        #expect(!index.locations.cache.exists)
    }
}

@Test func aStalledDownloadWithTheClientInPlaceDoesNotHoldUpTheIndex() throws {
    try withIndex { base, root, warnings in
        try base.locations.roaming.makeDirectory()
        let clock = TestClock()
        var index = base
        index.patience = clock.patience
        clock.onSleep = { Issue.record("The index waited for a client already on disk.") }
        try Files.write("chunk", to: root.appending(path: ".partial/ros64.exe.chunks"))
        try FileManager.default.setAttributes([.modificationDate: clock.now.addingTimeInterval(-600)],
                                              ofItemAtPath: root.appending(path: ".partial/ros64.exe.chunks").path)
        try index.write(root: root, version: "1")
        #expect(warnings.all.isEmpty)
        let entry = try #require(try games(index.index)["ros-origin"] as? [String: Any])
        #expect((entry["files"] as? [String: String])?.keys.sorted() == ["data/pak0", "x64/ros64.exe"])
    }
}
