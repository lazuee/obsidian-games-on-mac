import Foundation
import Testing
@testable import ObsidianCore

private typealias Button = InstallerScreen.Button

private func window(_ status: EngineStatus, wineRunning: Bool = false, lastLaunchFailure: String = "") -> InstallerWindow {
    var window = InstallerWindow(lastLaunchFailure: lastLaunchFailure)
    _ = window.handle(.opened(status, updated: false, wineRunning: wineRunning))
    return window
}

@Test func theScreenWaitsForStatusThenShowsWhyItFailed() {
    var window = InstallerWindow()
    #expect(window.screen == InstallerScreen(kind: .checking))
    _ = window.handle(.failedToOpen("Cannot check the engine.", status: nil))
    #expect(window.screen.kind == .failedToCheck)
    #expect(window.screen.progress?.problem == "Cannot check the engine.")
}

@Test func theInstallerStepsThroughEngineGameAndLaunch() {
    var screen = window(windowStatus(game: false, .engine)).screen
    #expect(screen.kind == .installer)
    #expect(screen.steps.map(\.current) == [true, false])
    #expect(screen.steps[0].detail == "Test\nDownloads and sets up Wine.")
    #expect(screen.primary == Button(title: "Install Engine", enabled: true, command: .start(.engine)))
    #expect(screen.secondary == nil)
    #expect(screen.trailing.map(\.title) == ["Uninstall…", "Collect Logs"])

    var engine = window(windowStatus(game: false, .ok))
    screen = engine.screen
    #expect(screen.steps.map(\.done) == [true, false] && screen.steps.map(\.current) == [false, true])
    #expect(screen.steps[1].detail == "Download the installer zip, then choose it here.")
    #expect(screen.primary == Button(title: "Run Installer", enabled: false, command: nil))
    #expect(screen.secondary == Button(title: "Choose File…", enabled: true, command: .choose))

    let setup = URL(filePath: "/Downloads/ROSOrigin-Full-Setup.exe")
    _ = engine.handle(.picked(setup))
    #expect(engine.screen.primary == Button(title: "Checking…", enabled: false, command: .start(.game(setup))))
    _ = engine.handle(.setupChecked(setup, problem: "Not the installer."))
    screen = engine.screen
    #expect(screen.steps[1].detail == "ROSOrigin-Full-Setup.exe — not accepted")
    #expect(screen.notices == [.init(text: "Not the installer.", warning: false)])
    #expect(screen.primary?.enabled == false)
    _ = engine.handle(.picked(setup))
    _ = engine.handle(.setupChecked(setup, problem: nil))
    #expect(engine.screen.primary == Button(title: "Run Installer", enabled: true, command: .start(.game(setup))))
    _ = engine.handle(.start(.game(setup)))
    screen = engine.screen
    #expect(screen.primary == Button(title: "Installing…", enabled: false, command: .start(.game(setup))))
    #expect(screen.secondary == nil && screen.busy && !screen.canChooseEngine)
    #expect(screen.trailing.allSatisfy { !$0.enabled })

    var ready = window(windowStatus(.ok), lastLaunchFailure: "Could not launch.")
    screen = ready.screen
    #expect(screen.steps[0].detail == "Test — Installed")
    #expect(screen.steps[1].detail == "Installed in C:\\ObsidianGames\\RosOrigin.")
    #expect(screen.notices == [.init(text: "Could not launch.", warning: false)])
    #expect(screen.primary == Button(title: "Launch", enabled: true, command: .launch))
    _ = ready.handle(.launch)
    #expect(ready.screen.primary == Button(title: "Launching…", enabled: false, command: .launch))
    #expect(ready.screen.notices.isEmpty && !ready.screen.canChooseEngine)
    _ = ready.handle(.handedOff)
    #expect(ready.screen.primary == Button(title: "Launched", enabled: false, command: .launch))
}

@Test func aMissingEngineUnderAGameOffersARestore() {
    let screen = window(windowStatus(.engine)).screen
    #expect(screen.steps[0].detail.hasSuffix("\nRestores Wine without reinstalling the game."))
    #expect(screen.primary?.command == .start(.engine))
}

@Test func theProgressBoxHidesADoneActionUnlessItCollectedLogs() {
    var installer = window(windowStatus(.ok))
    #expect(installer.screen.progress == nil)
    _ = installer.handle(.start(.clearShaders))
    #expect(installer.screen.progress?.phase == "Starting")
    _ = installer.handle(.event(.done("")))
    _ = installer.handle(.finished(.clearShaders, fresh: windowStatus(.ok)))
    #expect(installer.screen.progress == nil)

    _ = installer.handle(.start(.collectLogs))
    _ = installer.handle(.event(.done("/Users/test/Desktop/logs.zip")))
    _ = installer.handle(.finished(.collectLogs, fresh: windowStatus(.ok)))
    #expect(installer.screen.progress?.step == "/Users/test/Desktop/logs.zip")

    _ = installer.handle(.start(.uninstall))
    _ = installer.handle(.failed("The bottle is busy."))
    _ = installer.handle(.finished(.uninstall, fresh: windowStatus(.ok)))
    #expect(installer.screen.progress?.problem == "The bottle is busy.")
}

@Test func theSyncScreenOffersSyncThenRelaunch() {
    var sync = window(windowStatus(.update), wineRunning: true)
    var screen = sync.screen
    #expect(screen.kind == .outOfSync && screen.changes == ["wine/ntdll.dll"])
    #expect(screen.notices == [.init(text: "Obsidian Games or Wine is still running. Sync closes it first.", warning: true)])
    #expect(screen.primary == Button(title: "Sync 1 item", enabled: true, command: .start(.sync)))
    #expect(screen.secondary == nil)
    #expect(screen.trailing == [Button(title: "Collect Logs", enabled: true, command: .start(.collectLogs))])

    _ = sync.handle(.start(.sync))
    #expect(sync.screen.notices.isEmpty && sync.screen.primary?.enabled == false)
    _ = sync.handle(.failed("Could not sync."))
    _ = sync.handle(.finished(.sync, fresh: windowStatus(.update)))
    screen = sync.screen
    #expect(screen.secondary == Button(title: "Open Anyway", enabled: true, command: .launch))
    #expect(screen.progress?.problem == "Could not sync.")

    _ = sync.handle(.start(.sync))
    _ = sync.handle(.finished(.sync, fresh: windowStatus(.ok)))
    screen = sync.screen
    #expect(screen.kind == .outOfSync && screen.notices.isEmpty)
    #expect(screen.primary == Button(title: "Relaunch", enabled: true, command: .relaunch))
    #expect(screen.secondary == nil)
}

@Test func changingEnginesDoesNotCarryOverAFailedInstallOrLaunch() {
    let missing = windowStatus(.engine)
    var installer = window(missing, lastLaunchFailure: "Could not launch.")
    _ = installer.handle(.start(.engine))
    _ = installer.handle(.failed("Rosetta is not installed."))
    _ = installer.handle(.finished(.engine, fresh: missing))
    let other = EngineStatus(id: "other", title: "Other", name: "other", engine: true, game: true,
                             server: false, patches: .update, unpatched: ["one"])
    #expect(installer.handle(.engineChosen(other)) == [.remember(launchFailure: nil)])
    #expect(installer.launchFailure.isEmpty)
    #expect(installer.screen.progress == nil)
    #expect(installer.screen.engineID == other.id && !installer.screen.canChooseEngine)
    #expect(installer.screen.primary?.command == .start(.sync))
    #expect(installer.screen.secondary == nil)
}

@Test func anExperimentalEngineKeepsTheSyncWarningAndAction() throws {
    var status = windowStatus(.update)
    let warning = try #require(EngineDescriptor.mach9v040.experimentalWarning)
    status.experimentalWarning = warning
    let screen = window(status, wineRunning: true).screen
    #expect(screen.notices.count == 2)
    #expect(screen.notices.last == .init(text: "\(status.title) is experimental. \(warning)", warning: true))
    #expect(screen.primary?.command == .start(.sync))
}

@Test func theSyncButtonCountsItsItems() {
    let status = EngineStatus(id: "test", title: "Test", name: "Test", engine: true, game: true, server: false,
                              patches: .update, unpatched: ["a", "b"])
    #expect(window(status).screen.primary?.title == "Sync 2 items")
}
