import Foundation
import Testing
@testable import ObsidianCore

private func status(engine: Bool, game: Bool, patches: EngineStatus.Patches, unpatched: [String] = []) -> EngineStatus {
    EngineStatus(title: "T", name: "N", engine: engine, game: game, server: false, patches: patches, unpatched: unpatched)
}

@Test func statusKeepsTheShellContract() {
    let due = status(engine: true, game: true, patches: .update, unpatched: ["wine/x.dll"])
    #expect(due.needsSync && !due.ready)
    #expect(due.description == """
        engine_title=T
        engine_name=N
        engine=ok
        patched=ok
        patches=update
        unpatched_file=wine/x.dll
        game=ok
        ready=yes
        wineserver=stopped
        """)
}

@Test func statusIsNotReadyWithoutTheGame() {
    let fresh = status(engine: false, game: false, patches: .engine)
    #expect(!fresh.ready)
    #expect(fresh.description.contains("engine=missing\npatched=missing\npatches=engine\ngame=missing\nready=no"))
}

@Test func onlyInstallsNeedPrebuiltFiles() {
    let file = URL(filePath: "/tmp/setup.exe")
    for action in [Action.engine, .game(file), .configure, .patches, .sync] {
        #expect(action.needsPrebuilt)
    }
    for action in [Action.uninstall, .collectLogs, .copyScripts([file]), .clearShaders] {
        #expect(!action.needsPrebuilt)
    }
}

@Test func releaseZipKeepsTheUpdaterName() {
    #expect(BundleInfo.releaseZip(version: "1.2.3") == "Obsidian-Games-1.2.3")
}
