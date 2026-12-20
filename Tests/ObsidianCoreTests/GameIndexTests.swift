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
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil, engines: .fixed)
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
            "No game files found; installs.json was not written.",
        ])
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
