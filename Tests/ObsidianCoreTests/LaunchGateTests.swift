import Foundation
import Testing
@testable import ObsidianCore

private let launcher = URL(filePath: "/prefix/drive_c/ObsidianGames/RosOrigin/obs_launcher.exe")
private let ready = EngineStatus(id: "test", title: "T", name: "N", engine: true, game: true, server: false, patches: .ok, unpatched: [])
private let outOfSync = EngineStatus(id: "test", title: "T", name: "N", engine: true, game: true, server: false, patches: .update,
                                     unpatched: ["wine/x.dll"])

private func refusal(_ entry: LaunchEntry, launcher: URL? = launcher, usable: Bool = true) -> String? {
    switch LaunchGate.verdict(from: entry, launcher: launcher, engineUsable: usable) {
    case .success(let exe):
        #expect(exe == launcher)
        return nil
    case .failure(let failure): return failure.errorDescription
    }
}

@Test func everyEntryLaunchesAReadyBottle() {
    for entry in [LaunchEntry.appOpen(ready), .helper, .shortcut] { #expect(refusal(entry) == nil) }
}

@Test func onlyTheAppsOpenWaitsForASync() {
    #expect(refusal(.appOpen(outOfSync)) == "The bottle is not ready. Open Obsidian Games to finish setting it up.")
    #expect(refusal(.helper) == nil)
    #expect(refusal(.shortcut) == nil)
}

@Test func noEntryLaunchesWithoutTheLauncherOrAUsableEngine() {
    for entry in [LaunchEntry.appOpen(ready), .helper, .shortcut] {
        #expect(refusal(entry, launcher: nil) == "The launcher installation is missing.")
        #expect(refusal(entry, usable: false) == "The Wine engine or prefix needs repair. Choose Install Engine.")
    }
}
