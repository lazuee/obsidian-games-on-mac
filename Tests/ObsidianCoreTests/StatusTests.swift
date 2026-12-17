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

private func decide(game: Bool = true, issue: String? = nil, intel: Bool = true, unpatched: [String] = [],
                    missing: [String] = [], drift: [String] = []) -> EngineStatus {
    EngineStatus(title: "T", name: "N", facts: StatusFacts(game: game, engineIssue: issue, intelPrefix: intel,
                                                           unpatched: unpatched, missing: missing, drift: drift,
                                                           server: false))
}

@Test func aCleanBottleIsReady() {
    let clean = decide()
    #expect(clean.ready && clean.engine && clean.unpatched.isEmpty)
}

@Test func aDamagedEngineNeedsInstallingNotSyncing() {
    let damaged = decide(issue: "wine/.eng-source", missing: ["display gamma"])
    #expect(damaged.patches == .engine && !damaged.engine && !damaged.needsSync)
    #expect(damaged.unpatched == ["display gamma", "wine/.eng-source"])
}

@Test func anArmPrefixNeedsTheEngine() {
    let arm = decide(intel: false)
    #expect(arm.patches == .engine && !arm.engine && arm.unpatched.isEmpty)
}

@Test func anIssueIsListedOnce() {
    let file = "wine/lib/wine/x86_64-unix/ntdll.so"
    #expect(decide(issue: file, unpatched: [file]).unpatched == [file])
}

@Test func unpatchedFilesNeedASync() {
    let stale = decide(unpatched: ["wine/lib/wine/x86_64-unix/ntdll.so"])
    #expect(stale.patches == .update && stale.needsSync && !stale.engine)
}

@Test func driftCountsOnlyWithTheGame() {
    #expect(decide(game: false, drift: ["scripts"]).patches == .ok)
    let drifted = decide(drift: ["prebuilt/ntdll/ntdll.so"])
    #expect(drifted.patches == .update && drifted.needsSync)
    #expect(drifted.unpatched == ["prebuilt/ntdll/ntdll.so"])
}
