import Foundation
import Testing
@testable import ObsidianCore

private func catalog(_ major: Int, _ minor: Int, rosetta: Bool) -> EngineCatalog {
    EngineCatalog(system: MacOS(major, minor), rosetta: rosetta)
}

@Test func macOS26OffersCrossOverAndMach9040() {
    #expect(catalog(26, 4, rosetta: true).available.map(\.id) == ["cx26v030", "mach9v040"])
    #expect(catalog(26, 7, rosetta: false).available.map(\.id) == ["cx26v030", "mach9v040"])
    // mach9 0.4.0 needs 26.4.
    #expect(catalog(26, 3, rosetta: false).available.map(\.id) == ["cx26v030"])
}

@Test func macOS27OffersOnlyMach9081() {
    for rosetta in [true, false] {
        let engines = catalog(27, 0, rosetta: rosetta)
        #expect(engines.available.map(\.id) == ["mach9v081"])
        #expect(engines.automatic.id == "mach9v081")
        #expect(engines.resolve("cx26v030").id == "mach9v081")
    }
}

@Test func rosettaPicksTheDefaultOnMacOS26() {
    #expect(catalog(26, 4, rosetta: true).automatic.id == "cx26v030")
    #expect(catalog(26, 4, rosetta: false).automatic.id == "mach9v040")
    // Without an ARM64 engine for this release, CrossOver is still the one offered.
    #expect(catalog(26, 0, rosetta: false).automatic.id == "cx26v030")
}

@Test func theSettingChoosesAnyEngineThisMacRuns() {
    let engines = catalog(26, 4, rosetta: true)
    #expect(engines.resolve("mach9v040").id == "mach9v040")
    #expect(engines.resolve(nil).id == "cx26v030")
    #expect(engines.resolve("mach9v081").id == "cx26v030")
    #expect(engines.resolve("nonsense").id == "cx26v030")
}

@Test func eachEngineHasItsOwnFolder() {
    let locations = Locations(environment: [:], home: URL(filePath: "/home"), userCache: nil, engines: .fixed)
    let resources = locations.resources
    #expect(locations.engine(for: .cx26v030).root == resources.appending(path: "wine"))
    #expect(locations.engine(for: .mach9v040).root == resources.appending(path: "wine-mach9v4"))
    let modern = locations.engine(for: .mach9v081)
    #expect(modern.root == resources.appending(path: "wine-mach9v8"))
    #expect(modern.wine == modern.root.appending(path: "wine.app/Contents/SharedSupport/wine/bin/wine"))
    #expect(modern.loader == modern.root.appending(path: "wine.app/Contents/MacOS/wine"))
}

@Test func choosingAnEngineKeepsTheRestOfTheConfig() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let locations = Locations(environment: [:], home: root, userCache: nil, engines: .fixed)
    let engines = EngineCatalog(system: MacOS(26, 4), rosetta: true)

    try Settings.setEngine("mach9v040", in: locations)
    #expect(engines.engine(for: locations).id == "mach9v040")
    #expect(try String(contentsOf: locations.config, encoding: .utf8)
        == Settings.defaultText.replacingOccurrences(of: "WINE_ENGINE=\n", with: "WINE_ENGINE=mach9v040\n"))

    try Files.write("# mine\nMAX_FPS=90\n", to: locations.config)
    try Settings.setEngine("mach9v040", in: locations)
    try Settings.setEngine(nil, in: locations)
    #expect(try String(contentsOf: locations.config, encoding: .utf8) == "# mine\nMAX_FPS=90\nWINE_ENGINE=\n")
    #expect(engines.engine(for: locations).id == "cx26v030")
}

@Test func thePrefixArchMustMatchTheEngine() throws {
    let prefix = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: prefix) }
    let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
    try kernel.parent.makeDirectory()
    try peImage(machine: 0xaa64, characteristics: 0x2022, magic: 0x20b).write(to: kernel)
    #expect(Prefix.matches(prefix, .mach9v040) && !Prefix.matches(prefix, .cx26v030))
    try peImage(machine: 0x8664, characteristics: 0x2022, magic: 0x20b).write(to: kernel)
    #expect(Prefix.matches(prefix, .cx26v030) && !Prefix.matches(prefix, .mach9v081))
}

@Test func anUnpatchedEngineNeedsNoPrebuiltFiles() throws {
    let empty = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try EngineDescriptor.mach9v081.verifyPrebuilt(at: empty)
    #expect(throws: Failure.self) { try EngineDescriptor.cx26v030.verifyPrebuilt(at: empty) }
}

@Test func onlyAnEngineThisMacRunsCanBeChosen() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let locations = Locations(environment: [:], home: root, userCache: nil, engines: .fixed)
    let release = Build.release(in: root)
    let build = Build(checkout: false, source: release.source, prebuilt: release.prebuilt, patches: release.patches,
                      tool: release.tool, engines: EngineCatalog(system: MacOS(26, 4), rosetta: true),
                      version: release.version, buildNumber: release.buildNumber, installedApp: release.installedApp,
                      environment: [:])
    let installer = try Installer(locations, build)
    let warning = try #require(EngineDescriptor.mach9v040.experimentalWarning)
    #expect(installer.engineList == """
        cx26v030\tCrossOver 26.3 (Wine 11.0)\t(selected, default)
        mach9v040\tMach9 0.4.0 (Wine 11.21, ARM64) — Experimental\t\(warning)
        """)
    let wine = EngineWine(engine: installer.engine, locations: installer.locations, build: build)
    let command = try wine.command(for: .launcher(executable: root.appending(path: "obs_launcher.exe")))
    #expect(command.environment["WINE_MAC_ENGINES"] == """
        cx26v030=CrossOver 26.3 (Wine 11.0)
        mach9v040=Mach9 0.4.0 (Wine 11.21, ARM64) — Experimental
        """)
    let error = #expect(throws: Failure.self) { try installer.choose(engine: "mach9v081") }
    #expect(error?.errorDescription == "This Mac can't run the engine mach9v081. Choose one of: cx26v030, mach9v040, or auto.")

    try installer.choose(engine: "mach9v040")
    let switched = try Installer(locations, build)
    #expect(switched.engine.descriptor.id == "mach9v040")
    #expect(switched.engine.layout.root == locations.engine(for: .mach9v040).root)
    #expect(switched.status().description.hasSuffix("engine_id=mach9v040"))
    #expect(!switched.status().engine)

    let reset = try switched.perform(.clearData([.settings]))
    #expect(reset.id == "cx26v030")
    #expect(reset.experimentalWarning == nil)
}

@Test func mach9WarningsFollowTheChoiceWithoutChangingTheInstallAction() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? Files.fm.removeItem(at: root) }
    let locations = Locations(environment: [:], home: root, userCache: nil, engines: .fixed)
    func status(_ engine: EngineDescriptor) throws -> EngineStatus {
        try Installer(locations, .release(in: root, engine: engine)).status()
    }
    var window = InstallerWindow()
    _ = window.handle(.opened(try status(.mach9v040), updated: false, wineRunning: false))
    let notice = try #require(window.screen.notices.first)
    #expect(notice.warning && notice.text.contains("experimental") && notice.text.contains("AlphaGuard blocked the game"))
    #expect(window.screen.primary?.command == .start(.engine))
    #expect(window.screen.engineID == "mach9v040" && window.screen.canChooseEngine)
    _ = window.handle(.engineChosen(try status(.cx26v030)))
    #expect(window.screen.engineID == "cx26v030" && window.screen.notices.isEmpty)

    _ = window.handle(.engineChosen(try status(.mach9v081)))
    let untested = try #require(window.screen.notices.first)
    #expect(untested.warning && untested.text.contains("experimental") && !untested.text.contains("AlphaGuard"))
}

@Test func onlyCrossOverStartsAppsFromLoaderBundles() {
    #expect(EngineDescriptor.cx26v030.appLoaders)
    // mach9's signed loader can't be linked into another bundle, patched or not.
    #expect(EngineDescriptor.mach9v040.patched && !EngineDescriptor.mach9v040.appLoaders)
    #expect(!EngineDescriptor.mach9v081.patched && !EngineDescriptor.mach9v081.appLoaders)
}
