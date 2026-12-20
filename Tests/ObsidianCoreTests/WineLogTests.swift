import Foundation
import Testing
@testable import ObsidianCore

private func header(_ engine: EngineDescriptor, second: TimeInterval = 0) -> String {
    let build = Build.release(in: FileManager.default.temporaryDirectory)
    return WineLog(engine: engine, build: build).header(at: Date(timeIntervalSince1970: second))
}

@Test func wineHeadersIdentifyTheBuildAndWineVersionInUTC() {
    #expect(header(.cx26v030) ==
        "=== Obsidian Games launch 1970-01-01T00:00:00Z engine=cx26v030 wine=11.0 app=1.2.3 build=1.2.3 ===")
    #expect(header(.mach9v040, second: 2) ==
        "=== Obsidian Games launch 1970-01-01T00:00:02Z engine=mach9v040 wine=11.21 app=1.2.3 build=1.2.3 ===")
}

@Test func onlyRunningTheLauncherAppendsAHeaderBeforeBothStreams() throws {
    try withBottle { bottle in
        let locations = bottle.locations
        let build = Build.release(in: locations.home, environment: ["PRIVATE": "not for the log"])
        let installer = try Installer(locations, build)
        let wine = EngineWine(engine: installer.engine, locations: locations, build: build)
        let loader = installer.engine.layout.wine
        try Files.write("#!/bin/bash\nset -euo pipefail\necho output\necho warning >&2\n", to: loader)
        try Files.fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: loader.path)
        #expect(try wine.run(.registry(["query"])))
        #expect(try String(contentsOf: locations.log, encoding: .utf8) == "output\nwarning\n")
        #expect(!locations.wineLog.exists)

        try Files.write("previous partial line", to: locations.wineLog)
        let exe = locations.home.appending(path: "private-launcher.exe")
        let command = try wine.command(for: .launcher(executable: exe))
        #expect(try String(contentsOf: locations.wineLog, encoding: .utf8) == "previous partial line")
        #expect(try command.run())
        let log = try String(contentsOf: locations.wineLog, encoding: .utf8)
        #expect(log.hasPrefix("previous partial line\n=== Obsidian Games launch "))
        #expect(log.hasSuffix(" engine=cx26v030 wine=11.0 app=1.2.3 build=1.2.3 ===\noutput\nwarning\n"))
        #expect(!log.contains("private-launcher") && !log.contains("not for the log") && !log.contains(locations.home.path))
    }
}

@Test func theExecHandoffAlsoLogsBeforeWineTakesOver() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? Files.fm.removeItem(at: root) }
    let log = root.appending(path: "wine.log")
    await #expect(processExitsWith: .success) { [log = log as URL] in
        let build = Build.release(in: log.parent, engine: .mach9v040)
        let command = LaunchCommand(loader: URL(filePath: "/bin/echo"), arguments: ["child output"],
                                    workingDirectory: nil, environment: [:], log: log,
                                    launch: WineLog(engine: .mach9v040, build: build))
        try command.execute()
    }
    let lines = try String(contentsOf: log, encoding: .utf8).split(whereSeparator: \.isNewline)
    #expect(lines.count == 2)
    #expect(lines.first?.contains(" engine=mach9v040 wine=11.21 ") == true)
    #expect(lines.last == "child output")
}

@Test func wineFindingsNeverCrossLaunchBoundaries() {
    let first = header(.cx26v030)
    let last = header(.mach9v040, second: 1)
    let log = "\(first)\nwine: Unhandled page fault\r\n\(last)\r\n"
    #expect(WineLog.summary(in: log + "quoted: \(first)", for: "mach9v040") == "\(last)\nnone")
    #expect(WineLog.summary(in: log, for: "mach9v040") == "\(last)\nnone")
    let failure = log + "wine: Unhandled exception in this launch"
    #expect(WineLog.summary(in: failure, for: "mach9v040") ==
        "\(last)\nThe program crashed: Unhandled exception in this launch.")
    #expect(WineLog.summary(in: failure, for: "cx26v030") ==
        "\(last)\nLast launch used a different engine. See wine.log.")

    let retry = header(.mach9v040, second: 2)
    #expect(WineLog.summary(in: "\(failure)\n\(retry)\n", for: "mach9v040") == "\(retry)\nnone")
}

@Test func unmarkedLogsAreNotAttributedToAnEngine() {
    let old = "wine: Unhandled page fault"
    #expect(WineLog.summary(in: old, for: "mach9v040") ==
        "Unscoped (no launch header in this excerpt)\nThe program crashed: Unhandled page fault.")
    for suffix in ["", " incomplete"] {
        let interrupted = "\(header(.cx26v030))\n\(old)\n=== Obsidian Games launch\(suffix)"
        #expect(WineLog.summary(in: interrupted, for: "cx26v030") == "Unreadable launch header. See wine.log.")
    }
}
