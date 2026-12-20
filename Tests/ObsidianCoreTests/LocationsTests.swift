import Foundation
import Testing
@testable import ObsidianCore

private let home = URL(filePath: "/tmp/og-home")

@Test func everyLocationDerivesFromTheHomeFolder() {
    let locations = Locations(environment: [:], home: home, userCache: nil, engines: .fixed)
    let support = home.appending(path: "Library/Application Support/\(BundleInfo.appName)")
    #expect(locations.support == support)
    #expect(locations.prefix == support.appending(path: "bottle.app/Contents/Resources/prefix"))
    #expect(locations.game == support.appending(path: "data/game"))
    #expect(locations.using(.mach9v040).prefix == support.appending(path: "bottle.app/Contents/Resources/prefix-mach9v4"))
    #expect(locations.downloads == home.appending(path: "Library/Caches/\(BundleInfo.appName)/downloads"))
    #expect(locations.log == home.appending(path: "Library/Logs/\(BundleInfo.appName)/install.log"))
}

@Test func aSupportOverrideMovesTheWholeBottle() {
    let support = URL(filePath: "/tmp/og-elsewhere")
    let locations = Locations(environment: ["OG_SUPPORT": support.path, "OG_LOGS": ""], home: home, userCache: nil, engines: .fixed)
    #expect(locations.bottle == support.appending(path: "bottle.app"))
    #expect(locations.game.path.hasPrefix(support.path + "/"))
    // An empty override counts as unset.
    #expect(locations.logs == home.appending(path: "Library/Logs/\(BundleInfo.appName)"))
}

@Test func aChildProcessRebuildsTheSameLocations() {
    let parent = Locations(environment: ["OG_SUPPORT": "/tmp/og-support", "OG_CACHE": "/tmp/og-cache",
                                         "OG_GAME_DIR": "/tmp/og-game"], home: home, userCache: nil, engines: .fixed)
    // A helper Wine starts may see a different HOME; the exported roots decide.
    let child = Locations(environment: parent.exported, home: URL(filePath: "/tmp/other-home"),
                          userCache: nil, engines: .fixed)
    #expect(child.support == parent.support)
    #expect(child.logs == parent.logs)
    #expect(child.cache == parent.cache)
    #expect(child.downloads == parent.downloads)
    #expect(child.game == parent.game)
}

@Test func unboundLocationsUseTheEngineConfigChooses() throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: scratch) }
    let catalog = EngineCatalog(engines: [.cx26v030, .mach9v040], system: MacOS(26, 5), rosetta: true)
    let before = Locations(environment: [:], home: scratch, userCache: nil, engines: catalog)
    #expect(before.prefix.lastPathComponent == EngineDescriptor.cx26v030.prefixFolder)
    try Settings.setEngine(EngineDescriptor.mach9v040.id, in: before)
    let after = Locations(environment: [:], home: scratch, userCache: nil, engines: catalog)
    #expect(after.prefix.lastPathComponent == EngineDescriptor.mach9v040.prefixFolder)
    // Without Rosetta the automatic choice is native.
    let native = EngineCatalog(engines: [.cx26v030, .mach9v040], system: MacOS(26, 5), rosetta: false)
    try Settings.setEngine(nil, in: before)
    #expect(Locations(environment: [:], home: scratch, userCache: nil, engines: native).prefix.lastPathComponent
            == EngineDescriptor.mach9v040.prefixFolder)
}
