import Foundation
import Testing
@testable import ObsidianCore

private let home = URL(filePath: "/tmp/og-home")

@Test func everyLocationDerivesFromTheHomeFolder() {
    let locations = Locations(environment: [:], home: home, userCache: nil)
    let support = home.appending(path: "Library/Application Support/\(BundleInfo.appName)")
    #expect(locations.support == support)
    #expect(locations.prefix == support.appending(path: "bottle.app/Contents/Resources/prefix"))
    #expect(locations.game == locations.prefix.appending(path: "drive_c/ObsidianGames"))
    #expect(locations.downloads == home.appending(path: "Library/Caches/\(BundleInfo.appName)/downloads"))
    #expect(locations.log == home.appending(path: "Library/Logs/\(BundleInfo.appName)/install.log"))
}

@Test func aSupportOverrideMovesTheWholeBottle() {
    let support = URL(filePath: "/tmp/og-elsewhere")
    let locations = Locations(environment: ["OG_SUPPORT": support.path, "OG_LOGS": ""], home: home, userCache: nil)
    #expect(locations.bottle == support.appending(path: "bottle.app"))
    #expect(locations.game.path.hasPrefix(support.path + "/"))
    // An empty override counts as unset.
    #expect(locations.logs == home.appending(path: "Library/Logs/\(BundleInfo.appName)"))
}

@Test func aChildProcessRebuildsTheSameLocations() {
    let parent = Locations(environment: ["OG_SUPPORT": "/tmp/og-support", "OG_CACHE": "/tmp/og-cache",
                                         "OG_GAME_DIR": "/tmp/og-game"], home: home, userCache: nil)
    // A helper Wine starts may see a different HOME; the exported roots decide.
    let child = Locations(environment: parent.exported, home: URL(filePath: "/tmp/other-home"),
                          userCache: nil)
    #expect(child.support == parent.support)
    #expect(child.logs == parent.logs)
    #expect(child.cache == parent.cache)
    #expect(child.downloads == parent.downloads)
    #expect(child.game == parent.game)
}
