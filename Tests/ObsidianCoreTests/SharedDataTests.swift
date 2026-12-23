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
    func check(removing: Bool) throws {
        try withShared { data, locations in
            for windows in layout.keys { try Files.write(windows, to: locations.inPrefix(windows).appending(path: "a/file")) }
            if removing { try data.preserveBeforeRemoval(keepingGame: true) } else { try data.link() }
            for (windows, mac) in layout {
                #expect(locations.outside(mac).appending(path: "a/file").text == windows)
                #expect(locations.inPrefix(windows).exists != removing)
            }
        }
    }
    try check(removing: false)
    try check(removing: true)
}

/// A registry file Wine can load, told apart by `id`.
private func registry(_ id: String) -> String { "WINE REGISTRY Version 2\n\n#arch=win64\n\n\"Id\"=\"\(id)\"\n" }

@Test func theRegistryIsLinkedOutOfTheBottle() throws {
    try withShared { data, locations in
        let names = ["system.reg", "user.reg", "userdef.reg"]
        for name in names { try Files.write(registry(name), to: locations.inPrefix(name)) }
        for _ in 1...2 {
            try data.link()
            for name in names {
                #expect(locations.inPrefix(name).isLink)
                #expect(locations.outside("registry/\(name)").text == registry(name))
            }
            #expect(try Files.fm.contentsOfDirectory(atPath: locations.outside("registry").path).sorted() == names)
        }
        // The app may start Wine before it links again, so the links can't depend on the path.
        let moved = locations.home.appending(path: "Moved")
        try Files.fm.moveItem(at: locations.support, to: moved)
        for name in names {
            #expect(moved.appending(path: "bottle.app/Contents/Resources/prefix/\(name)").text == registry(name))
        }
    }
}

@Test func theRegistryInUseReplacesAnOlderOne() throws {
    func check(removing: Bool) throws {
        try withShared { data, locations in
            let kept = locations.outside("registry/user.reg")
            try Files.write(registry("used"), to: locations.inPrefix("user.reg"))
            try Files.write(registry("older"), to: kept)
            for _ in 1...2 {
                if removing { try data.preserveBeforeRemoval(keepingGame: true) } else { try data.link() }
                #expect(kept.text == registry("used"))
                #expect(Files.previous(kept).text == registry("older"))
            }
        }
    }
    try check(removing: false)
    try check(removing: true)
}

@Test func aDamagedRegistryIsNeverLinked() throws {
    try withShared { data, locations in
        let file = locations.inPrefix("system.reg"), kept = locations.outside("registry/system.reg")
        try Files.write(registry("first"), to: file)
        try data.link()

        // What a save that ran out of space leaves behind the link.
        try Files.write("", to: kept)
        try data.link()
        #expect(!file.exists && !file.isLink)

        // Wine then starts a new one, which takes its place.
        try Files.write(registry("second"), to: file)
        try data.link()
        #expect(file.isLink && kept.text == registry("second"))
        #expect(!Files.previous(kept).exists)

        // A damaged file in the prefix doesn't replace a good one either.
        try Files.write("", to: file)
        try data.link()
        #expect(file.isLink && kept.text == registry("second"))
    }
}

@Test func aRegistryLinkedElsewhereIsCopiedHere() throws {
    try withShared { data, locations in
        let file = locations.inPrefix("user.reg"), other = locations.outside("data/user.reg")
        try Files.write(registry("other"), to: other)
        try Files.fm.createSymbolicLink(at: file, withDestinationURL: other)
        try data.link()
        #expect(file.physicalPath == locations.outside("registry/user.reg").physicalPath)
        #expect(file.text == registry("other") && other.text == registry("other"))
    }
}

@Test func aBottleLinkedToAnotherDiskKeepsItsRegistry() throws {
    try withShared { data, locations in
        let file = locations.inPrefix("user.reg"), disk = locations.home.appending(path: "Disk/bottle.app")
        try Files.write(registry("used"), to: file)
        try disk.parent.makeDirectory()
        try Files.fm.moveItem(at: locations.bottle, to: disk)
        try Files.fm.createSymbolicLink(at: locations.bottle, withDestinationURL: disk)
        var reasons: [String] = []
        data.linkGame { reasons.append($0) }
        #expect(reasons.count == 1 && reasons.first?.hasPrefix("The registry stays in the bottle: ") == true)
        #expect(!file.isLink && file.text == registry("used"))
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
        // The game still runs from the prefix, so only removing the bottle has to stop.
        var reasons: [String] = []
        data.linkGame { reasons.append($0) }
        #expect(reasons.count == 1 && reasons.first?.hasPrefix(data.programs.windows.path) == true)
        #expect(data.game.dropFirst().allSatisfy { $0.windows.isLink })

        try Files.fm.removeItem(at: data.account.mac)
        let error = #expect(throws: Failure.self) { try data.preserveBeforeRemoval(keepingGame: true) }
        #expect(error?.errorDescription?.hasPrefix("There are files in both \(data.programs.windows.path) and ") == true)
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

@Test func aLinkIntoTheBottleStopsItsRemoval() throws {
    try withShared { data, locations in
        let inside = locations.prefix.appending(path: "drive_c/Games")
        try Files.write("MZ", to: inside.appending(path: "Launcher/obs_launcher.exe"))
        try Files.fm.createSymbolicLink(at: data.programs.windows, withDestinationURL: inside)
        #expect(throws: Failure.self) { try data.preserveBeforeRemoval(keepingGame: true) }
        #expect(inside.appending(path: "Launcher/obs_launcher.exe").exists)
    }
}

@Test func anotherAccountsProfileStopsTheRemoval() throws {
    try withShared { data, locations in
        let other = locations.users.appending(path: "someone/AppData/Roaming/Origin Games/Origin Games Launcher")
        try Files.write("signed in", to: other.appending(path: "settings.json"))
        let error = #expect(throws: Failure.self) { try data.preserveBeforeRemoval(keepingGame: false) }
        #expect(error?.errorDescription?.hasPrefix("Back up the other launcher profile at \(other.path)") == true)
    }
}
