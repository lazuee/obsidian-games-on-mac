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
