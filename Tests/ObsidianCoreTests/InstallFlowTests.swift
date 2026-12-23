import Foundation
import Testing
@testable import ObsidianCore

/// A folder holding the setup and its first span, as the user downloads them.
private func setupFolder(in locations: Locations) throws -> URL {
    let folder = locations.home.appending(path: "Downloads/ROSOrigin")
    try Files.write("OBSIDIAN SOFTWARE DEVELOPMENT", to: folder.appending(path: "ROSOrigin-Full-Setup.exe"))
    try Files.write("span", to: folder.appending(path: "ROSOrigin-Full-Setup-1.bin"))
    return folder
}

/// A bottle with the game installed through a fake Wine.
private func withGame(_ body: (Installer, FakeWine) throws -> Void) throws {
    try withBottle { base in
        let wine = FakeWine(base.locations)
        let installer = try base.with(wine)
        try installer.perform(.game(setupFolder(in: installer.locations)))
        try body(installer, wine)
    }
}

@Test func theGameInstallsThroughItsSetupAndLeavesTheBottleReady() throws {
    try withGame { installer, wine in
        #expect(wine.plans.contains("setup"))
        #expect(installer.locations.ready.regularFile)
        #expect(installer.status().ready)
    }
}

@Test func theSetupsFilesAreNeverInTheBottle() throws {
    try withGame { installer, _ in
        let programs = SharedData(locations: installer.locations).programs
        #expect(programs.windows.isLink)
        #expect(programs.mac.appending(path: "RosOrigin/x64/ros64.exe").text == "MZ game")
        #expect(DataItem.engine.targets(in: installer.locations) == [installer.locations.bottle])
    }
}

@Test func aKeptGameNeedsOnlyAnotherEngine() throws {
    try withGame { installer, wine in
        let locations = installer.locations
        let engine = locations.home.appending(path: "engine")
        try Files.fm.copyItem(at: locations.engine.root, to: engine)
        let system = locations.prefix.appending(path: "system.reg")
        let computer = try #require(system.text), launcher = Registry(locations).launcher
        try installer.perform(.uninstall)
        #expect(!locations.bottle.exists)

        // What unpacking the download again leaves, then the real install over it.
        try locations.engine.root.parent.makeDirectory()
        try Files.fm.moveItem(at: engine, to: locations.engine.root)
        try installer.perform(.engine)

        #expect(wine.plans.filter { $0 == "setup" }.count == 1)
        #expect(installer.status().ready)
        // The launcher finds the PC it signed in on, and its own entries.
        #expect(system.isLink && system.text == computer)
        let registry = Registry(locations)
        #expect(registry.version == "1.0.0")
        #expect(registry.gameFolder?.appending(path: "x64/ros64.exe").text == "MZ game")
        let error = #expect(throws: FakeWine.Launched.self) { try installer.launch(from: .helper) }
        guard case .launcher(let exe) = error?.plan else { Issue.record("Expected the launcher plan"); return }
        #expect(exe == launcher)
    }
}

@Test func installingTheEngineRepairsAMissingOrDamagedRegistry() throws {
    func check(linked: Bool = true, _ damage: (URL) throws -> Void) throws {
        try withGame { installer, _ in
            let registry = SharedData(locations: installer.locations).registry
            if !linked { try moveBack(registry) }
            try damage(linked ? registry.mac : registry.windows)
            // Wine must not start: it would save an empty registry, or not run at all.
            #expect(!installer.status().engine)
            #expect(throws: Failure.self) { try installer.launch(from: .helper) }
            #expect(throws: Failure.self) { try installer.perform(.sync) }

            try installer.perform(.engine)
            // The kept game is registered again.
            #expect(installer.status().ready && Registry(installer.locations).version == "1.0.0")
            #expect(SharedRegistry.names.allSatisfy { registry.windows.appending(path: $0).isLink })
        }
    }
    try check { try Files.fm.removeItem(at: $0) }
    for name in ["system.reg", "user.reg"] {
        for linked in [true, false] {
            try check(linked: linked) { try Files.write("", to: $0.appending(path: name)) }
            // A save that stopped in the middle of an entry leaves the first line.
            try check(linked: linked) {
                let file = $0.appending(path: name)
                try Files.write(String(#require(file.text).dropLast(3)), to: file)
            }
        }
    }
}

@Test func aSetupThatLeavesNoGameDoesNotCountAsInstalled() throws {
    try withBottle { base in
        let wine = FakeWine(base.locations)
        wine.setupInstalls = false
        let installer = try base.with(wine)
        let error = #expect(throws: Failure.self) { try installer.perform(.game(setupFolder(in: installer.locations))) }
        #expect(error?.errorDescription == "The setup did not finish: the game client is not on disk.")
        #expect(!installer.locations.ready.exists)
    }
}

@Test func syncStopsWineAndRepatchesTheEngine() throws {
    try withGame { installer, wine in
        let live = installer.engine.layout.libraries.appending(path: "x86_64-unix/b.so")
        try Files.write("stock so", to: live)
        #expect(installer.status().needsSync)
        wine.running = [4242]

        let status = try installer.perform(.sync)

        #expect(status.ready)
        #expect(wine.signals == [SIGTERM])
        #expect(installer.engine.unpatched().isEmpty)
    }
}

@Test func syncGivesEachCrossOverAppItsOwnLoaderForGameMode() throws {
    try withGame { installer, _ in
        let locations = installer.locations
        let entries = [locations.gameApp.appending(path: "Contents/MacOS/ros64.exe"),
                       locations.guardApp.appending(path: "Contents/MacOS/agc.exe"),
                       locations.launcher.appending(path: "Contents/MacOS/obs_launcher.exe")]
        let loader = installer.engine.layout.loader
        // Earlier installs put the same inode behind all three executable paths.
        for entry in entries {
            try Files.removeFile(entry)
            try Files.fm.linkItem(at: loader, to: entry)
        }
        let status = installer.status()
        #expect(status.needsSync)
        #expect(status.unpatched.count == entries.count)

        #expect(try installer.perform(.sync).ready)
        for entry in entries {
            #expect(try entry.resourceValues(forKeys: [.linkCountKey]).linkCount == 1)
            #expect(Files.matches(loader, entry, mode: 0o755))
        }
    }
}

@Test func aDriftedAppIsListedThenRepairedBySync() throws {
    try withGame { installer, _ in
        let plist = installer.locations.gameApp.appending(path: "Contents/Info.plist")
        let info = try #require(NSMutableDictionary(contentsOf: plist))
        info["CFBundleShortVersionString"] = "0.0.0"
        try info.write(to: plist)
        let status = installer.status()
        #expect(status.needsSync)
        #expect(status.unpatched == ["App metadata: ROS Origin.app/Contents/Info.plist CFBundleShortVersionString"])

        #expect(try installer.perform(.sync).ready)
    }
}

@Test func stoppingWineEscalatesToSIGKILL() throws {
    try withBottle { base in
        let wine = FakeWine(base.locations)
        wine.running = [4242]
        wine.endsOn = SIGKILL
        try wine.stop()
        #expect(wine.signals == [SIGTERM, SIGKILL])
    }
}

@Test func aFreshBootThatMakesAnARMPrefixIsRejected() throws {
    try withBottle { base in
        let wine = FakeWine(base.locations)
        wine.bootMachine = 0xaa64
        let installer = try base.with(wine)
        try Files.fm.removeItem(at: installer.locations.prefix)

        let error = #expect(throws: Failure.self) { try installer.perform(.engine) }

        #expect(error?.errorDescription == "Wine did not create an x86_64 prefix.")
        #expect(wine.plans == ["boot fresh"])
        #expect(!installer.locations.prefix.exists)
    }
}

@Test func aFailedRegistryWriteNamesTheSetting() throws {
    try withGame { installer, wine in
        wine.registryWorks = false
        try Files.removeFile(installer.locations.prefix.appending(path: "user.reg"))
        try Files.write("WINE REGISTRY Version 2\n", to: installer.locations.prefix.appending(path: "user.reg"))
        let error = #expect(throws: Failure.self) { try installer.perform(.configure) }
        #expect(error?.errorDescription == "Could not configure display gamma. See \(installer.locations.log.path).")
    }
}

@Test func settingsAreCheckedAfterWineserverSavesThem() throws {
    try withGame { installer, wine in
        try Files.write("WINE REGISTRY Version 2\n", to: installer.locations.prefix.appending(path: "user.reg"))
        wine.serverSaves = false
        let error = #expect(throws: Failure.self) { try installer.perform(.configure) }
        #expect(error?.errorDescription?.hasPrefix("Settings did not take: display gamma: ") == true)

        wine.serverSaves = true
        try installer.perform(.configure)
        #expect(Registry(installer.locations).missing.isEmpty)
    }
}

@Test func theLauncherTakesOverThisProcess() throws {
    try withGame { installer, _ in
        let error = #expect(throws: FakeWine.Launched.self) { try installer.launch(from: .helper) }
        guard case .launcher(let exe) = error?.plan else { Issue.record("Expected the launcher plan"); return }
        #expect(exe.lastPathComponent == "obs_launcher.exe")
    }
}

/// The game's folder as earlier releases had it, in the bottle.
private func moveBack(_ folder: SharedFolder) throws {
    try Files.removeFile(folder.windows)
    try Files.fm.moveItem(at: folder.mac, to: folder.windows)
}

private func moveBack(_ registry: SharedRegistry) throws {
    for name in SharedRegistry.names { try Files.copy(registry.mac.appending(path: name), to: registry.windows.appending(path: name)) }
    try Files.fm.removeItem(at: registry.mac)
}

@Test func anOlderInstallMovesOutOfTheBottleWhenItOpens() throws {
    try withGame { installer, wine in
        let shared = SharedData(locations: installer.locations), programs = shared.programs
        try moveBack(programs)
        try moveBack(shared.registry)
        #expect(installer.status().ready)

        // Not under a running game, whose paths would break for a moment.
        wine.running = [4242]
        #expect(throws: FakeWine.Launched.self) { try installer.launch(from: .helper) }
        #expect(programs.inPrefix && !programs.mac.exists && !shared.registry.mac.exists)

        // Nor when there is no telling whether one runs.
        wine.running = []
        wine.processesReadable = false
        #expect(throws: FakeWine.Launched.self) { try installer.launch(from: .helper) }
        #expect(programs.inPrefix && !shared.registry.mac.exists)

        wine.processesReadable = true
        #expect(throws: FakeWine.Launched.self) { try installer.launch(from: .helper) }
        #expect(programs.windows.isLink)
        #expect(programs.mac.appending(path: "RosOrigin/obs_launcher.exe").text == "MZ launcher")
        #expect(SharedRegistry.names.allSatisfy { shared.registry.windows.appending(path: $0).isLink })
        #expect(installer.status().ready)
    }
}

@Test func filesOnBothSidesDoNotStopTheLauncher() throws {
    try withGame { installer, _ in
        let programs = SharedData(locations: installer.locations).programs
        try moveBack(programs)
        try Files.write("other", to: programs.mac.appending(path: "file"))
        #expect(throws: FakeWine.Launched.self) { try installer.launch(from: .helper) }
        #expect(installer.locations.log.text?.contains("\(programs.windows.path) stays in the bottle") == true)
        // Removing the bottle would lose one of them.
        #expect(throws: Failure.self) { try installer.perform(.uninstall) }
        #expect(programs.windows.appending(path: "RosOrigin/obs_launcher.exe").exists)
    }
}

@Test func aDamagedEngineCannotStartTheLauncher() throws {
    try withGame { installer, _ in
        try Files.write("other", to: installer.engine.layout.loader)
        let error = #expect(throws: Failure.self) { try installer.launch(from: .helper) }
        #expect(error?.errorDescription == "The Wine engine or prefix needs repair. Choose Install Engine.")
    }
}

@Test func settingsAlreadyInPlaceStartNoWine() throws {
    try withGame { installer, wine in
        let before = wine.plans
        let missing = try Registry(installer.locations).apply(via: wine)
        #expect(missing.isEmpty)
        #expect(wine.plans == before)
    }
}

/// Collects events from a background action without data races.
private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [InstallEvent] = []
    func send(_ event: InstallEvent) { lock.withLock { list.append(event) } }
    var done: String? {
        lock.withLock { list.compactMap { if case .done(let text) = $0 { text } else { nil } }.last }
    }
}

@Test func collectedLogsLandOnTheDesktopWithTheHomeFolderHidden() throws {
    try withBottle { base in
        let events = Events()
        let installer = try Installer(base.locations, base.build, wine: FakeWine(base.locations), send: events.send)
        let home = installer.locations.home.path
        try Files.write("opened \(home)/Library/game.cfg\n", to: installer.locations.log)

        try installer.perform(.collectLogs)

        let zip = try #require(events.done.map { URL(filePath: $0) })
        #expect(zip.parent.path == installer.locations.home.appending(path: "Desktop").path)
        let unzipped = installer.locations.home.appending(path: "unzipped")
        try ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", zip.path, unzipped.path])
        let folder = unzipped.appending(path: zip.deletingPathExtension().lastPathComponent)
        let log = try String(contentsOf: folder.appending(path: installer.locations.log.lastPathComponent), encoding: .utf8)
        #expect(log.contains("opened ~/Library/game.cfg"))
        #expect(!log.contains(home))
        #expect(folder.appending(path: "system.txt").regularFile)
    }
}
