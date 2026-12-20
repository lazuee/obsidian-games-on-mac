import Foundation
import Testing
@testable import ObsidianCore

private func withLocations(_ body: (Locations) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    try body(Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil, engines: .fixed))
}

private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

private func links(_ link: URL, to target: URL) -> Bool { link.isLink && link.physicalPath == target.physicalPath }

private func kernel(_ machine: UInt16, in prefix: URL) throws {
    let file = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
    try file.parent.makeDirectory()
    try peImage(machine: machine, characteristics: 0x2022, magic: 0x20b).write(to: file)
}

@Test func anOlderPrefixMovesItsGameAndRegistryIntoData() throws {
    try withLocations { locations in
        let prefix = locations.prefix
        try Files.write("client", to: prefix.appending(path: "drive_c/ObsidianGames/RosOrigin/obs_launcher.exe"))
        for name in SharedData.registry { try Files.write(name, to: prefix.appending(path: name)) }
        let shared = SharedData(locations: locations)
        #expect(shared.unlinked(in: prefix).count == 4)

        try shared.link(in: prefix)
        #expect(try text(locations.game.appending(path: "RosOrigin/obs_launcher.exe")) == "client")
        #expect(links(prefix.appending(path: "drive_c/ObsidianGames"), to: locations.game))
        for name in SharedData.registry {
            #expect(try text(locations.data.appending(path: name)) == name)
            #expect(links(prefix.appending(path: name), to: locations.data.appending(path: name)))
        }
        #expect(shared.unlinked(in: prefix).isEmpty)
    }
}

@Test func everyEnginesPrefixLinksTheSameData() throws {
    try withLocations { locations in
        let shared = SharedData(locations: locations)
        try Files.write("first", to: locations.prefix.appending(path: "user.reg"))
        try shared.link(in: locations.prefix)

        // Another engine's prefix, booted before it was linked, keeps its own copy aside.
        let other = locations.using(.mach9v040).prefix
        try Files.write("second", to: other.appending(path: "user.reg"))
        try shared.link(in: other)
        #expect(links(other.appending(path: "user.reg"), to: locations.data.appending(path: "user.reg")))
        #expect(try text(other.appending(path: "user.reg")) == "first")
        #expect(try text(Files.previous(other.appending(path: "user.reg"))) == "second")
        #expect(links(other.appending(path: "drive_c/ObsidianGames"), to: locations.game))
    }
}

@Test func aRegistryConflictNeverStopsTheApp() throws {
    // Wine can stop between booting a prefix and linking it, more than once.
    try withLocations { locations in
        let shared = SharedData(locations: locations)
        let file = locations.prefix.appending(path: "user.reg")
        try Files.write("shared", to: locations.data.appending(path: "user.reg"))
        for copy in ["one", "two", "shared"] {
            try Files.removeFile(file)
            try Files.write(copy, to: file)
            try shared.link(in: locations.prefix)
            #expect(links(file, to: locations.data.appending(path: "user.reg")))
        }
        let first = Files.previous(file)
        #expect(try text(first) == "one")
        #expect(try text(URL(filePath: first.path + "-2")) == "two")
        // A copy that matches data/ isn't kept again.
        #expect(!URL(filePath: first.path + "-3").exists)
        #expect(try text(locations.data.appending(path: "user.reg")) == "shared")
    }
}

@Test func aRegistryFileIsLinkedOnlyOnceDataHoldsIt() throws {
    // wineserver would replace a link to a missing file with a file of its own.
    try withLocations { locations in
        let shared = SharedData(locations: locations)
        try shared.link(in: locations.prefix)
        for name in SharedData.registry { #expect(!locations.prefix.appending(path: name).isLink) }
        #expect(locations.game.isDirectory)
        #expect(shared.unlinked(in: locations.prefix).isEmpty)
    }
}

@Test func gameFilesOnBothSidesAreNeverMerged() throws {
    try withLocations { locations in
        try Files.write("shared", to: locations.game.appending(path: "a"))
        let inPrefix = locations.prefix.appending(path: "drive_c/ObsidianGames")
        try Files.write("prefix", to: inPrefix.appending(path: "b"))
        #expect(throws: Failure.self) { try SharedData(locations: locations).link(in: locations.prefix) }
        #expect(try text(locations.game.appending(path: "a")) == "shared")
        #expect(try text(inPrefix.appending(path: "b")) == "prefix")
    }
}

@Test func theAccountInDataMovesIntoItsOwnFolder() throws {
    try withLocations { locations in
        try Files.write("signed in", to: locations.data.appending(path: "settings.json"))
        try Files.write("user", to: locations.data.appending(path: "user.reg"))
        try Files.write("client", to: locations.game.appending(path: "a"))
        try LauncherData(locations: locations).moveIntoOwnFolder()
        let account = LauncherData(locations: locations).mac
        #expect(account == locations.data.appending(path: "launcher"))
        #expect(try text(account.appending(path: "settings.json")) == "signed in")
        #expect(try text(locations.data.appending(path: "user.reg")) == "user")
        #expect(try text(locations.game.appending(path: "a")) == "client")
    }
}

@Test func anARM64PrefixAtTheOldPathBecomesThatEnginesOwn() throws {
    try withLocations { locations in
        let catalog = EngineCatalog(engines: [.cx26v030, .mach9v040], system: MacOS(26, 5), rosetta: true)
        let build = Build(checkout: false, source: locations.home, prebuilt: locations.home, patches: locations.home,
                          tool: locations.home, engines: catalog, version: "1.2.3", buildNumber: "1.2.3",
                          installedApp: locations.home, environment: [:])
        let installer = try Installer(locations, build, wine: FakeWine(locations))
        #expect(installer.engine.descriptor.id == EngineDescriptor.cx26v030.id)
        let legacy = installer.locations.prefix
        try kernel(0xaa64, in: legacy)

        try installer.adoptLegacyPrefix()
        let own = locations.using(.mach9v040).prefix
        #expect(Prefix.arch(own) == .arm64)
        #expect(!legacy.exists)

        // With both taken, CrossOver won't use an ARM64 prefix as its own.
        try kernel(0xaa64, in: legacy)
        #expect(throws: Failure.self) { try installer.adoptLegacyPrefix() }
        #expect(Prefix.arch(legacy) == .arm64 && Prefix.arch(own) == .arm64)

        // An Intel prefix there is CrossOver's.
        try kernel(0x8664, in: legacy)
        try installer.adoptLegacyPrefix()
        #expect(Prefix.arch(legacy) == .x86_64)
    }
}
