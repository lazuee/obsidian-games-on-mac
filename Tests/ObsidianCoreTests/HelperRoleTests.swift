import Foundation
import Testing
@testable import ObsidianCore

private func invocation(_ name: String, _ arguments: [String]) throws -> HelperInvocation {
    let executable = URL(filePath: "/tmp/Obsidian Games.app/Contents/MacOS/\(name)")
    return try HelperRole(executable: executable).invocation(arguments: arguments)
}

private let game = HelperInvocation.perform(.game(URL(filePath: "a b.exe").standardizedFileURL))

@Test func ordinaryAndRenamedHelpersDefaultToStatus() throws {
    for name in ["ogctl", "renamed", "run-old"] {
        #expect(try invocation(name, []) == .status)
        #expect(try invocation(name, ["launch"]) == .launch)
        #expect(try invocation(name, ["game", "a b.exe", ""]) == game)
        let error = #expect(throws: Failure.self) { try invocation(name, ["--cli", "status"]) }
        #expect(error?.errorDescription == "Unknown command: --cli")
    }
}

@Test func aShortcutAlwaysLaunchesRegardlessOfArguments() throws {
    for args in [[], ["status"], ["--cli", "uninstall"], ["60", "1"], ["mtld3d"]] {
        #expect(try invocation("run", args) == .launch)
    }
}

@Test func theBottleWithoutTheCLIFlagAcceptsOnlyTwoWriterArguments() throws {
    for args in [[], ["status"], ["launch"], ["mtld3d", "60", "1"]] {
        #expect(try invocation("bottle", args) == .ignore)
    }
    #expect(try invocation("bottle", ["60", "1"]) == .render(fps: "60", hdr: "1"))
}

@Test func theBottleForwarderTakesPriorityOverTwoWriterArguments() throws {
    #expect(try invocation("bottle", ["--cli"]) == .status)
    #expect(try invocation("bottle", ["--cli", "status"]) == .status)
    #expect(try invocation("bottle", ["--cli", "launch"]) == .launch)
    #expect(try invocation("bottle", ["--cli", "game", "a b.exe"]) == game)
}

@Test func explicitRendererCommandsRequireExactlyTwoArguments() throws {
    for (name, prefix) in [("ogctl", ["mtld3d"]), ("bottle", ["--cli", "mtld3d"])] {
        #expect(try invocation(name, prefix + ["90", "0"]) == .render(fps: "90", hdr: "0"))
        for args in [[], ["90"], ["90", "0", "extra"]] {
            let error = #expect(throws: Failure.self) { try invocation(name, prefix + args) }
            #expect(error?.errorDescription == "Expected MAX_FPS and GAME_HDR.")
        }
    }
}

@Test func theSettingsMenuCanDistinguishRendererExitCodes() throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: "og-renderer")
    try Files.temporary(beside: temp) { home in
        let game = home.appending(path: "Game Files")
        let locations = Locations(environment: ["OG_GAME_DIR": game.path], home: home, userCache: nil, engines: .fixed)
        func save() throws -> Int32 { try RendererConfig.write(fps: "60", hdr: "1", in: locations).rawValue }

        #expect(try save() == 4)
        try Files.write("game", to: game.appending(path: "RosOrigin/x64/ros64.exe"))
        #expect(try save() == 0)
        let config = game.appending(path: "RosOrigin/x64/mtld3d.conf")
        try Files.write("custom", to: config)
        #expect(try save() == 3)
        #expect(try String(contentsOf: config, encoding: .utf8) == "custom")
    }
}

@Test func everyHelperCommandParsesToWhatItRuns() throws {
    let table: [(String, HelperInvocation)] = [
        ("status", .status), ("verify-resources", .verifyResources), ("copy-scripts", .copyScripts),
        ("engine", .perform(.engine)), ("patches", .perform(.patches)), ("configure", .perform(.configure)),
        ("collect-logs", .perform(.collectLogs)), ("uninstall", .perform(.uninstall)),
        ("clear-shaders", .perform(.clearShaders)),
    ]
    for (command, expected) in table {
        #expect(try invocation("ogctl", [command]) == expected)
        #expect(try invocation("bottle", ["--cli", command]) == expected)
    }
    #expect(try invocation("ogctl", ["game", "/a/../b/setup.zip"]) == .perform(.game(URL(filePath: "/b/setup.zip"))))
    #expect(try invocation("ogctl", ["engine", "list"]) == .engines)
    #expect(try invocation("ogctl", ["engine", "use", "mach9v040"]) == .useEngine("mach9v040"))
    #expect(try invocation("ogctl", ["engine", "use", "auto"]) == .useEngine(nil))
    #expect(throws: Failure.self) { try invocation("ogctl", ["engine", "use"]) }
}

@Test func helperCommandsNameWhatIsWrong() throws {
    for (args, message) in [(["game"], "Missing argument for game."), (["game", ""], "Missing argument for game."),
                            (["sync"], "Unknown command: sync"), (["Status"], "Unknown command: Status")] {
        let error = #expect(throws: Failure.self) { try invocation("ogctl", args) }
        #expect(error?.errorDescription == message)
    }
}

@Test func progressLinesKeepTheShellScriptFormat() {
    #expect(InstallEvent.phase("Installing the engine").helperLine == "@phase Installing the engine")
    #expect(InstallEvent.step("Booting").helperLine == "@step Booting")
    #expect(InstallEvent.warning("Slow disk").helperLine == "@warn Slow disk")
    #expect(InstallEvent.download(10, 200).helperLine == "@progress Wine engine 10 200")
    #expect(InstallEvent.done("").helperLine == "@done")
    #expect(InstallEvent.done("Ready").helperLine == "@done Ready")
}

@Test func clearDataTakesAllOrTheItemsByName() throws {
    #expect(try invocation("ogctl", ["clear-data", "all"]) == .perform(.clearData(Set(DataItem.allCases))))
    #expect(try invocation("ogctl", ["clear-data", "logs", "caches", "logs"]) == .perform(.clearData([.logs, .caches])))
    let names = "game, profile, settings, downloads, caches, logs"
    for (args, message) in [([String](), "Name what to clear: all, or any of \(names)."),
                            (["all", "logs"], "Unknown data: all. Choose all, or any of \(names)."),
                            (["Logs"], "Unknown data: Logs. Choose all, or any of \(names).")] {
        let error = #expect(throws: Failure.self) { try invocation("ogctl", ["clear-data"] + args) }
        #expect(error?.errorDescription == message)
    }
}
