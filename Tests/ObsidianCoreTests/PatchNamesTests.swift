import Foundation
import Testing
@testable import ObsidianCore

// The app and the Wine patches each spell out the environment variables and registry values
// they share. Nothing reports a name that only one side knows, so these tests compare the two.

/// The quoted names in the code that all the patches together add to Wine.
private func patchedNames() throws -> Set<String> {
    let folder = URL(filePath: #filePath).parent.parent.parent.appending(path: "patches")
    var uses: [String: Int] = [:]
    for patch in try Component.allCases.flatMap({ try $0.patches(in: folder) }) {
        let lines = try String(contentsOf: patch, encoding: .utf8).split(whereSeparator: \.isNewline)
        // The description before the first hunk can contain a "- " list.
        for line in lines.drop(while: { !$0.hasPrefix("@@") }) {
            // A later patch can remove what an earlier one added.
            let change = line.hasPrefix("+") ? 1 : line.hasPrefix("-") ? -1 : 0
            guard change != 0 else { continue }
            // Wine's Unix code spells wide strings as {'M','a','x',0}.
            for match in line.replacing("','", with: "").matches(of: /["'](\w+)["']/) {
                uses[String(match.1), default: 0] += change
            }
        }
    }
    return Set(uses.filter { $0.value > 0 }.keys)
}

@Test func theAppAndThePatchesUseTheSameVariables() throws {
    try withBottle { installer in
        let locations = installer.locations
        // Rich Presence and a user's own mtld3d.conf each add a variable.
        try Files.write("DISCORD_RPC=1\n", to: locations.config)
        let game = locations.game.appending(path: "RosOrigin")
        try Files.write("game", to: game.appending(path: "ros64.exe"))
        try Files.write("# mine\n", to: game.appending(path: "mtld3d.conf"))

        let wine = EngineWine(engine: installer.engine, locations: locations, build: installer.build)
        let exe = locations.prefix.appending(path: "drive_c/app.exe")
        let plans: [LaunchPlan] = [.boot(prefix: locations.prefix, fresh: true), .registry(["add"]),
                                   .setup(executable: exe, log: locations.log), .launcher(executable: exe)]
        let sent = Set(try plans.flatMap { try wine.command(for: $0).environment.keys }.filter { $0.hasPrefix("WINE_") })
        let read = try patchedNames().filter { $0.hasPrefix("WINE_") }
        // The engine's own compatdb.so reads this one.
        #expect(sent.subtracting(read) == ["WINE_COMPATDB"])
        // The patched launcher sets this one for the game it starts.
        #expect(read.subtracting(sent) == ["WINE_MAC_LAUNCHER_PID"])
    }
}

@Test func thePatchesReadTheMacDriverSettingsTheAppWrites() throws {
    let written = Set(Registry.settings.filter { $0.section.hasSuffix("Mac Driver") }.map(\.name))
    let read = try patchedNames()
    // Stock Wine reads this one. The patches may read more: some of their switches are on by default.
    #expect(written.subtracting(read) == ["AllowSetGamma"])
}
