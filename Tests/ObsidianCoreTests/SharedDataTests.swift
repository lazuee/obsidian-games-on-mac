import Foundation
import Testing
@testable import ObsidianCore

/// Every folder by the path the launcher and the game use in the prefix, and
/// where the app keeps it instead, spelled out so a rename shows up here.
private let layout = [
    "drive_c/users/crossover/AppData/Roaming/Origin Games/Origin Games Launcher": "data",
    "drive_c/ObsidianGames": "game/ObsidianGames",
    "drive_c/users/crossover/AppData/Local/NetEase": "game/AppData/Local/NetEase",
    "drive_c/users/crossover/AppData/Roaming/CC": "game/AppData/Roaming/CC",
    "drive_c/users/crossover/AppData/Roaming/Netease": "game/AppData/Roaming/Netease",
    "drive_c/users/crossover/AppData/Roaming/ObsidianGames": "game/AppData/Roaming/ObsidianGames",
]

private extension Locations {
    func inPrefix(_ path: String) -> URL { prefix.appending(path: path) }
    func outside(_ path: String) -> URL { support.appending(path: path) }
}

private extension SharedData {
    /// What a launch does with the folders.
    func link() throws {
        try account.link()
        linkGame { Issue.record("\($0)") }
    }
}

private func withShared(_ body: (SharedData, Locations) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil)
    try locations.prefix.appending(path: "drive_c").makeDirectory()
    try body(SharedData(locations: locations), locations)
}

@Test func everySharedFolderIsALinkOutOfTheBottle() throws {
    try withShared { data, locations in
        try data.link()
        #expect(data.folders.count == layout.count)
        for (windows, mac) in layout {
            #expect(locations.inPrefix(windows).isLink)
            #expect(locations.inPrefix(windows).physicalPath == locations.outside(mac).physicalPath)
            #expect(locations.outside(mac).isDirectory && !locations.outside(mac).isLink)
        }
        // Linking again leaves the links and what is behind them alone.
        let link = locations.inPrefix("drive_c/ObsidianGames")
        let made = try Files.fm.attributesOfItem(atPath: link.path)[.systemFileNumber] as? Int
        try data.link()
        #expect(try Files.fm.attributesOfItem(atPath: link.path)[.systemFileNumber] as? Int == made)
        #expect(try Files.fm.contentsOfDirectory(atPath: link.parent.path).sorted() == ["ObsidianGames", "users"])
    }
}

@Test func whatThePrefixHoldsMovesOutOfIt() throws {
    try withShared { data, locations in
        for windows in layout.keys { try Files.write(windows, to: locations.inPrefix(windows).appending(path: "a/file")) }
        try data.link()
        for (windows, mac) in layout {
            #expect(locations.outside(mac).appending(path: "a/file").text == windows)
            #expect(locations.inPrefix(windows).isLink)
        }
    }
}

@Test func theAccountMovesOutBeforeTheBottleIsRemoved() throws {
    try withShared { data, _ in
        try Files.write("signed in", to: data.account.windows.appending(path: "settings.json"))
        try data.preserveBeforeRemoval(keepingGame: false)
        #expect(data.account.mac.appending(path: "settings.json").text == "signed in")
        #expect(!data.account.windows.exists)
    }
}

@Test func anEmptyFolderGivesWayToTheOneWithFiles() throws {
    try withShared { data, locations in
        try Files.write("kept", to: data.programs.mac.appending(path: "file"))
        try data.programs.windows.makeDirectory()
        // Finder leaves this in a folder it showed.
        try Files.write("", to: data.account.mac.appending(path: ".DS_Store"))
        try Files.write("moved", to: data.account.windows.appending(path: "file"))
        try data.link()
        #expect(data.programs.windows.appending(path: "file").text == "kept")
        #expect(data.account.mac.appending(path: "file").text == "moved")
    }
}

@Test func twoFoldersWithFilesAreNeverMerged() throws {
    try withShared { data, locations in
        for folder in [data.account, data.programs] {
            try Files.write("bottle", to: folder.windows.appending(path: "file"))
            try Files.write("outside", to: folder.mac.appending(path: "file"))
        }
        #expect(throws: Failure.self) { try data.account.link() }
        // The game still runs from the prefix.
        var reasons: [String] = []
        data.linkGame { reasons.append($0) }
        #expect(reasons.count == 1 && reasons.first?.hasPrefix(data.programs.windows.path) == true)
        #expect(data.game.dropFirst().allSatisfy { $0.windows.isLink })
        #expect(data.programs.windows.appending(path: "file").text == "bottle")
        #expect(data.programs.mac.appending(path: "file").text == "outside")
        // Nothing but the folders: no link left half made.
        #expect(try Files.fm.contentsOfDirectory(atPath: locations.prefix.appending(path: "drive_c").path).sorted()
            == ["ObsidianGames", "users"])
    }
}

@Test func aLinkToAnEarlierSupportFolderPointsHereAgain() throws {
    try withShared { data, locations in
        for folder in data.folders {
            try Files.write("here", to: folder.mac.appending(path: "file"))
            try folder.windows.parent.makeDirectory()
            try Files.fm.createSymbolicLink(atPath: folder.windows.path, withDestinationPath: "/tmp/og-old-home\(folder.mac.path)")
        }
        try data.link()
        for folder in data.folders { #expect(folder.windows.appending(path: "file").text == "here") }
    }
}

@Test func theUsersOwnLinkToTheGameOutlivesThePrefix() throws {
    try withShared { data, locations in
        let disk = locations.home.appending(path: "Disk/ObsidianGames")
        try Files.write("MZ", to: disk.appending(path: "Launcher/obs_launcher.exe"))
        try Files.fm.createSymbolicLink(at: data.programs.windows, withDestinationURL: disk)
        try data.link()
        #expect(data.programs.windows.physicalPath == disk.physicalPath)

        try Files.fm.removeItem(at: locations.bottle)
        try locations.prefix.appending(path: "drive_c").makeDirectory()
        try data.link()
        #expect(data.programs.windows.physicalPath == disk.physicalPath)
        #expect(data.launcher == data.programs.windows.appending(path: "Launcher/obs_launcher.exe"))
        #expect(disk.appending(path: "Launcher/obs_launcher.exe").text == "MZ")
    }
}
