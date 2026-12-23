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
    var outside: URL { locations.home.appending(path: "Library/Application Support/Obsidian Games/data") }
}

private func withProfile(_ body: (SharedData, Profile) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil)
    try body(SharedData(locations: locations), Profile(locations: locations))
}

@Test func theLauncherProfileLinksToTheDataFolderOutsideTheBottle() throws {
    try withProfile { data, profile in
        try data.account.link()
        #expect(profile.inPrefix.isLink)
        #expect(profile.inPrefix.physicalPath == profile.outside.physicalPath)
        #expect(profile.outside.isDirectory && !profile.outside.isLink)
    }
}

@Test func aProfileTheLauncherWroteInThePrefixMovesOutOfIt() throws {
    try withProfile { data, profile in
        try Files.write("signed in", to: profile.inPrefix.appending(path: "settings.json"))
        try data.account.link()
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

@Test func anEmptyFolderGivesWayToTheOneWithFiles() throws {
    try withProfile { data, profile in
        // Finder leaves this in a folder it showed.
        try Files.write("", to: profile.outside.appending(path: ".DS_Store"))
        try Files.write("signed in", to: profile.inPrefix.appending(path: "settings.json"))
        try data.account.link()
        #expect(profile.outside.appending(path: "settings.json").text == "signed in")
    }
}
