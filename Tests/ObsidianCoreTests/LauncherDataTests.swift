import Foundation
import Testing
@testable import ObsidianCore

/// Where the Flutter launcher keeps its profile in the prefix, and where the
/// app keeps it instead, spelled out so a rename shows up here.
private struct Profile {
    let locations: Locations
    var inPrefix: URL {
        locations.home.appending(path: "Library/Application Support/Obsidian Games/bottle.app/Contents/Resources/prefix"
            + "/drive_c/users/crossover/AppData/Roaming/Origin Games/Origin Games Launcher")
    }
    var outside: URL { locations.home.appending(path: "Library/Application Support/Obsidian Games/data/launcher") }
}

private func withProfile(_ body: (LauncherData, Profile) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil, engines: .fixed)
    try body(LauncherData(locations: locations), Profile(locations: locations))
}

@Test func theLauncherProfileLinksToTheDataFolderOutsideTheBottle() throws {
    try withProfile { data, profile in
        try data.link()
        #expect(profile.inPrefix.isLink)
        #expect(profile.inPrefix.physicalPath == profile.outside.physicalPath)
        #expect(profile.outside.isDirectory && !profile.outside.isLink)
    }
}

@Test func aProfileTheLauncherWroteInThePrefixMovesOutOfIt() throws {
    try withProfile { data, profile in
        try Files.write("signed in", to: profile.inPrefix.appending(path: "settings.json"))
        try data.link()
        #expect(try String(contentsOf: profile.outside.appending(path: "settings.json"), encoding: .utf8) == "signed in")
        #expect(profile.inPrefix.isLink)
    }
    try withProfile { data, profile in
        try Files.write("signed in", to: profile.inPrefix.appending(path: "settings.json"))
        try data.preserveBeforeRemoval()
        #expect(try String(contentsOf: profile.outside.appending(path: "settings.json"), encoding: .utf8) == "signed in")
        #expect(!profile.inPrefix.exists)
    }
}
