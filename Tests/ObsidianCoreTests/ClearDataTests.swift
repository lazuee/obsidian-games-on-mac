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

@Test func removingTheEngineAndTheGameKeepsTheAccountForTheNextInstall() throws {
    try withData { installer, locations in
        let shared = SharedData(locations: locations)
        let profile = shared.account.mac.appending(path: "settings.json")
        try installer.perform(.clearData([.engine, .game]))
        #expect(!locations.bottle.exists && !shared.gameRoot.exists && !locations.ready.exists)
        #expect(try String(contentsOf: profile, encoding: .utf8) == "signed in")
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
