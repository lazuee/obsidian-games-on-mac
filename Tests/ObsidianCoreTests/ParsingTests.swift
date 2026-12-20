import Foundation
import Testing
@testable import ObsidianCore

// Parsers only: nothing here reads the real bottle, home or Application Support.

@Test func settingsFollowTheLauncherRules() throws {
    let values = try Settings.parse("""
        # comment
        MAX_FPS=30
        export GAME_HDR="1"   # trailing comment
        WINEDEBUG='+seh'
        UNKNOWN=1
        MAX_FPS=144
          RUST_LOG=
        """)
    #expect(values == ["MAX_FPS": "144", "GAME_HDR": "1", "WINEDEBUG": "+seh", "RUST_LOG": ""])
}

@Test func settingsIgnoreMalformedLines() throws {
    #expect(try Settings.parse("MAX_FPS=60 extra\nWINEMSYNC = 1\n").isEmpty)
}

private let locations = Locations(environment: [:], home: URL(filePath: "/tmp/og-home"), userCache: nil, engines: .fixed)

@Test func registryReadsSectionsAndReportsMissingSettings() {
    let reg = Registry(contents: Data(#"""
        WINE REGISTRY Version 2

        [Software\\Obsidian Games\\Games\\ros-origin] 1734000000
        "Version"="1.2.3"

        [Software\\Wine\\Mac Driver] 1734000000
        "AllowSetGamma"="n"
        """#.utf8), in: locations)
    #expect(reg.version == "1.2.3")
    let missing = reg.missing
    #expect(!missing.contains { $0.hasPrefix("display gamma:") })
    #expect(missing.contains { $0.hasPrefix("launcher width:") })
    // The pointer grab is applied but never reported as missing.
    #expect(!missing.contains { $0.hasPrefix("pointer grab:") })
}

@Test func registryWithEverySettingHasNothingMissing() {
    var text = ""
    for setting in Registry.settings {
        let section = setting.section.replacingOccurrences(of: "\\", with: "\\\\")
        text += "[\(section)] 1\n\"\(setting.name)\"=\"\(setting.value)\"\n\n"
    }
    #expect(Registry(contents: Data(text.utf8), in: locations).missing.isEmpty)
}

@Test func redactionHidesTheAccount() {
    let text = Redaction(home: "/Users/alex", names: ["alex"]).apply("""
        /Users/alex/Library/Logs and C:\\users\\Alex\\AppData and Z:\\\\Users\\\\alex\\\\x
        Could not write /Users/alex. See C:\\users\\alex.
        """)
    #expect(text == """
        ~/Library/Logs and C:\\users\\<user>\\AppData and Z:\\\\Users\\\\<user>\\\\x
        Could not write ~. See C:\\users\\<user>.
        """)
}

@Test func redactionLeavesOtherFoldersWhole() {
    let text = "/Users/alexander/x /Users/alex.old/y C:\\users\\alex-2\\z /Users/alex_b"
    #expect(Redaction(home: "/Users/alex", names: ["alex"]).apply(text) == text)
}

@Test func logExplainerNamesKnownProblemsOnce() {
    let findings = LogExplainer.findings(in: """
        err:module:import_dll Library MSVCP140.dll (which is needed by L"C:\\\\game.exe") not found
        err:module:import_dll Library MSVCP140.dll (which is needed by L"C:\\\\other.exe") not found
        err:mscoree:CLRMetaHost_GetVersionFromFile Wine Mono is not installed
        fixme:powershell:wmain stub
        wine: Unhandled page fault on read access to 0000000000000000
        """)
    #expect(findings == [.missingDLL("msvcp140.dll"), .needsWineMono, .usesPowerShell,
                         .crashed("Unhandled page fault on read access to 0000000000000000")])
}

@Test func settingsDefaultsKeepTheirText() {
    #expect(Settings.defaultText == """
        # Obsidian Games on Mac: settings. Edit, then quit and open the app again.
        WINEMSYNC=1
        # Wine's log channels (-all = quiet)
        WINEDEBUG=-all
        # CrossOver: frame limit in frames per second (0 for no limit)
        MAX_FPS=60
        # CrossOver: 1 enables HDR boost; 0 keeps the game in SDR.
        GAME_HDR=0
        # CrossOver: 1 shares the game's Rich Presence with Discord or Equibop.
        DISCORD_RPC=0
        # The Wine engine's id (ogctl engine list); empty picks one for this Mac
        WINE_ENGINE=

        """)
}

@Test func settingsDefaultsParseBackToThemselves() throws {
    let values = try Settings.parse(Settings.defaultText)
    #expect(values == ["WINEMSYNC": "1", "WINEDEBUG": "-all", "MAX_FPS": "60", "GAME_HDR": "0",
                       "DISCORD_RPC": "0", "WINE_ENGINE": ""])
}
