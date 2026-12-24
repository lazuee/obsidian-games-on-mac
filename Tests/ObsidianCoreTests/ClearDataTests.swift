import Foundation
import Testing
@testable import ObsidianCore

/// A bottle with every item Clear Data knows, linked and signed in, under a temporary home.
private func withData(_ body: (Installer, Locations) throws -> Void) throws {
    try withBottle { bottle in
        let installer = try bottle.with(FakeWine(bottle.locations))
        let locations = installer.locations
        try AppBundles.writeBottle(in: locations, build: installer.build)
        let shared = SharedData(locations: locations)
        try shared.account.link()
        shared.linkGame { Issue.record("\($0)") }
        try Files.write("signed in", to: shared.account.mac.appending(path: "settings.json"))
        try Files.write("MZ launcher", to: shared.programs.windows.appending(path: "Launcher/obs_launcher.exe"))
        try Files.write("1.0\n", to: locations.ready)
        try Files.write("MAX_FPS=60\n", to: locations.config)
        try Files.write("engine", to: locations.downloads.appending(path: "engine.tar.xz"))
        try Files.write("shader", to: locations.cache.appending(path: "d3dcompiler/test/a.bin"))
        try Files.write("log", to: locations.log)
        try body(installer, locations)
    }
}

@Test func clearingEverythingLeavesNoneOfTheAppsFiles() throws {
    try withData { installer, locations in
        let neighbour = locations.support.parent.appending(path: "Other App/keep.txt")
        try Files.write("keep", to: neighbour)

        try installer.perform(.clearData(Set(DataItem.allCases)))

        for folder in [locations.support, locations.cache, locations.logs] { #expect(!folder.exists) }
        #expect(neighbour.exists)
    }
}

@Test func eachItemRemovesOnlyItsOwnFiles() throws {
    let kept: [DataItem: (Locations) -> URL] = [
        .engine: { $0.prefix }, .game: { SharedData(locations: $0).programs.mac },
        .profile: { SharedData(locations: $0).account.mac }, .settings: { $0.config },
        .downloads: { $0.downloads }, .caches: { $0.cache.appending(path: "d3dcompiler") }, .logs: { $0.log },
    ]
    for item in DataItem.allCases {
        try withData { installer, locations in
            try installer.perform(.clearData([item]))
            for (other, file) in kept {
                #expect(file(locations).exists == (other != item), "clearing \(item) and checking \(other)")
            }
        }
    }
}

@Test func removingTheEngineKeepsTheGameAndTheAccount() throws {
    func check(_ remove: (Installer) throws -> Void, linked: Bool) throws {
        try withData { installer, locations in
            let shared = SharedData(locations: locations)
            let system = shared.registry.mac.appending(path: "system.reg"), computer = system.text
            if !linked {
                // As earlier releases left them: all of it in the prefix itself.
                for folder in shared.folders {
                    try Files.removeFile(folder.windows)
                    try Files.fm.moveItem(at: folder.mac, to: folder.windows)
                }
                for name in SharedRegistry.names {
                    try Files.copy(shared.registry.mac.appending(path: name), to: shared.registry.windows.appending(path: name))
                }
                try Files.fm.removeItem(at: shared.registry.mac)
            }
            try remove(installer)
            #expect(!locations.bottle.exists)
            #expect(system.text == computer && computer?.contains("MachineGuid") == true)
            #expect(shared.account.mac.appending(path: "settings.json").text == "signed in")
            #expect(shared.programs.mac.appending(path: "Launcher/obs_launcher.exe").text == "MZ launcher")
            // The game only needs an engine again.
            #expect(locations.ready.exists)
            let status = installer.status()
            #expect(status.game && !status.engine && !status.ready)
        }
    }
    for linked in [true, false] {
        try check({ try $0.perform(.uninstall) }, linked: linked)
        try check({ try $0.perform(.clearData([.engine])) }, linked: linked)
    }
}

@Test func removingTheGameKeepsTheEngineAndTheAccount() throws {
    for linked in [true, false] {
        try withData { installer, locations in
            let shared = SharedData(locations: locations)
            if !linked {
                for folder in shared.game {
                    try Files.removeFile(folder.windows)
                    try Files.fm.moveItem(at: folder.mac, to: folder.windows)
                }
            }
            try installer.perform(.clearData([.game]))
            #expect(shared.game.allSatisfy { !$0.windows.exists && !$0.mac.exists })
            #expect(!locations.ready.exists && !installer.status().game)
            #expect(installer.engine.issue == nil && Prefix.isUsable(locations.prefix))
            #expect(shared.account.windows.appending(path: "settings.json").text == "signed in")
        }
    }
}

@Test func theRegistryGoesWithTheLastOfTheEngineAndTheGame() throws {
    for order in [[DataItem.engine, .game], [.game, .engine]] {
        try withData { installer, locations in
            let registry = SharedData(locations: locations).registry.mac
            try installer.perform(.clearData([order[0]]))
            #expect(SharedRegistry.isValid(registry.appending(path: "system.reg")))
            try installer.perform(.clearData([order[1]]))
            #expect(!registry.exists)
        }
    }
}

@Test func theGameElsewhereInThePrefixIsNotRemovedWithTheEngine() throws {
    try withData { installer, locations in
        let drive = locations.prefix.appending(path: "dosdevices/c:")
        try drive.parent.makeDirectory()
        try Files.fm.createSymbolicLink(atPath: drive.path, withDestinationPath: "../drive_c")
        let client = locations.prefix.appending(path: "drive_c/Games/RosOrigin")
        try Files.write("MZ game", to: client.appending(path: "x64/ros64.exe"))
        try Files.write(#"""
            [Software\Obsidian Games\Games\ros-origin] 0
            "InstallPath"="C:\Games\RosOrigin"

            """#, to: locations.prefix.appending(path: "user.reg"))

        let error = #expect(throws: Failure.self) { try installer.perform(.uninstall) }
        #expect(error?.errorDescription?.hasPrefix("The game is in \(client.physicalPath ?? "") and would be removed") == true)
        #expect(client.appending(path: "x64/ros64.exe").exists)

        // Nor would removing only the game files remove it, so nothing is.
        #expect(throws: Failure.self) { try installer.perform(.clearData([.game])) }
        #expect(SharedData(locations: locations).launcher != nil && locations.ready.exists)

        try installer.perform(.clearData([.engine, .game]))
        #expect(!locations.bottle.exists)
    }
}

@Test func foldersFinderShowedAreRemovedLikeEmptyOnes() throws {
    try withData { installer, locations in
        let shared = SharedData(locations: locations)
        try Files.fm.removeItem(at: shared.programs.mac.appending(path: "Launcher"))
        try Files.fm.removeItem(at: shared.account.mac.appending(path: "settings.json"))
        for folder in [shared.gameRoot, shared.gameRoot.appending(path: "AppData")] + shared.folders.map(\.mac) {
            try Files.write("", to: folder.appending(path: ".DS_Store"))
        }
        try installer.perform(.clearData([.engine]))
        #expect(!shared.gameRoot.exists && !shared.account.mac.exists && !shared.registry.mac.exists)
    }
}

@Test func removingTheEngineRemembersAGameOnADisconnectedDisk() throws {
    let places: [(SharedData) -> URL] = [{ $0.programs.mac }, { $0.gameRoot }]
    for place in places {
        try withData { installer, locations in
            let shared = SharedData(locations: locations), folder = place(shared)
            let disk = locations.home.appending(path: "Disk"), unplugged = locations.home.appending(path: "Unplugged")
            try Files.fm.moveItem(at: folder, to: disk)
            try Files.fm.createSymbolicLink(at: folder, withDestinationURL: disk)
            try Files.fm.moveItem(at: disk, to: unplugged)

            try installer.perform(.clearData([.engine]))
            #expect(!locations.bottle.exists && !installer.status().game)

            try Files.fm.moveItem(at: unplugged, to: disk)
            #expect(installer.status().game && shared.registry.mac.exists)
        }
    }
}

@Test func sizesCountTheGameApartFromTheEngineWhereverItIs() throws {
    try withData { _, locations in
        let programs = SharedData(locations: locations).programs
        try Data(count: 5_000_000).write(to: programs.mac.appending(path: "data.grf"))
        let linked = [DataItem.engine, .game].map { $0.size(in: locations) }
        #expect(linked[1] >= 5_000_000 && linked[0] > 0 && linked[0] < 1_000_000)

        try Files.removeFile(programs.windows)
        try Files.fm.moveItem(at: programs.mac, to: programs.windows)
        #expect([DataItem.engine, .game].map { $0.size(in: locations) } == linked)
    }
}

@Test func removingTheAccountWithTheBottleKeptSignsOut() throws {
    try withData { installer, locations in
        let data = SharedData(locations: locations).account
        try installer.perform(.clearData([.profile]))
        #expect(!data.mac.exists)
        #expect(locations.ready.exists)
        // The next launch makes an empty profile behind the same link.
        try data.link()
        #expect(try Files.fm.contentsOfDirectory(atPath: data.windows.path).isEmpty)
    }
    try withData { installer, locations in
        let data = SharedData(locations: locations).account
        try Files.fm.removeItem(at: data.windows)
        try Files.write("older", to: data.windows.appending(path: "settings.json"))
        try installer.perform(.clearData([.profile]))
        #expect(!data.windows.exists && !data.mac.exists)
    }
}

@Test func clearingCachesKeepsTheDownloadsUnlessChosen() throws {
    try withData { installer, locations in
        #expect(DataItem.caches.targets(in: locations).map(\.lastPathComponent) == ["d3dcompiler"])
        #expect(DataItem.caches.size(in: locations) > 0)
        try installer.perform(.clearData([.caches, .downloads]))
        #expect(!locations.cache.exists)
    }
}

@Test func aDownloadsFolderOutsideTheCacheIsNeverRemoved() throws {
    try withData { _, base in
        let mine = base.home.appending(path: "Downloads")
        try Files.write("mine", to: mine.appending(path: "ROSOrigin.zip"))
        let locations = Locations(environment: ["OG_DOWNLOADS": mine.path], home: base.home, userCache: nil)
        let events = EventLog()
        let installer = try Installer(locations, .release(in: base.home), wine: FakeWine(locations)) { events.add($0) }
        #expect(DataItem.downloads.targets(in: locations).isEmpty)

        try installer.perform(.clearData([.downloads, .caches]))

        #expect(mine.appending(path: "ROSOrigin.zip").exists)
        #expect(!base.cache.exists)
        let warnings = events.all.compactMap { if case .warning(let text) = $0 { text } else { nil } }
        #expect(warnings == ["Kept \(mine.path): it isn't in the app's cache folder."])
    }
}

@Test func clearingWaitsForWineToStop() throws {
    try withData { installer, locations in
        let wine = FakeWine(locations)
        wine.running = [4242]
        let error = #expect(throws: Failure.self) { try installer.with(wine).perform(.clearData([.logs])) }
        #expect(error?.errorDescription == "The launcher or a game is running. Quit it, then try again.")
        #expect(locations.log.exists)
    }
}

@Test func clearingTheLogsWritesNoNewOne() throws {
    try withData { installer, locations in
        try installer.perform(.clearData([.logs]))
        #expect(!locations.logs.exists)
    }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [InstallEvent] = []
    func add(_ event: InstallEvent) { lock.withLock { events.append(event) } }
    var all: [InstallEvent] { lock.withLock { events } }
}
