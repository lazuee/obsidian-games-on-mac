import Foundation
import Testing
@testable import ObsidianCore

private extension Installer {
    var setupLog: URL { locations.build.appending(path: "game-setup.log") }
    var engineWine: EngineWine { EngineWine(engine: engine, locations: locations, build: build) }
}

@Test func everyPlanInheritsTheBuildEnvironmentWithoutStrayWineSettings() throws {
    try withBottle { installer in
        let inherited = ["KEEP": "1", "DOTNET_ROOT": "/dotnet", "WINEARCH": "win32", "WINELOADER": "/other/wine",
                         "OG_SUPPORT": "/elsewhere", "WINE_MAC_LAUNCHER_CONFIG": "/other/config.conf",
                         "WINE_MAC_DISCORD_RPC": "1"]
        let build = Build.release(in: installer.locations.home, engine: installer.engine.descriptor,
                                  environment: inherited)
        let wine = EngineWine(engine: installer.engine, locations: installer.locations, build: build)
        let plans: [LaunchPlan] = [.registry(["add"]), .boot(prefix: installer.locations.prefix, fresh: false),
                                   .setup(executable: installer.locations.prefix.appending(path: "setup.exe"),
                                          log: installer.setupLog),
                                   .launcher(executable: installer.locations.prefix.appending(path: "obs_launcher.exe"))]
        for plan in plans {
            let command = try wine.command(for: plan)
            let env = command.environment
            if case .launcher = plan {
                #expect(command.launch != nil)
                // The launcher needs the Settings path even when activity starts off.
                #expect(env["WINE_MAC_LAUNCHER_CONFIG"] == installer.locations.config.path)
            } else {
                #expect(command.launch == nil)
                #expect(env["WINE_MAC_LAUNCHER_CONFIG"] == nil)
            }
            #expect(env["KEEP"] == "1")
            #expect(env["DOTNET_ROOT"] == nil && env["WINEARCH"] == nil && env["WINELOADER"] == nil)
            #expect(env["WINE_MAC_DISCORD_RPC"] == nil)
            #expect(env["OG_SUPPORT"] == installer.locations.support.path)
            #expect(env["WINEPREFIX"] == installer.locations.prefix.path)
        }
    }
}

@Test func onlyAFreshBootAsksForA64BitPrefix() throws {
    try withBottle { installer in
        let stage = installer.locations.support.appending(path: "stage")
        let fresh = try installer.engineWine.command(for: .boot(prefix: stage, fresh: true))
        #expect(fresh.arguments == ["wineboot", "--init"])
        #expect(fresh.environment["WINEARCH"] == "win64")
        #expect(fresh.environment["WINEPREFIX"] == stage.path)
        let update = try installer.engineWine.command(for: .boot(prefix: installer.locations.prefix, fresh: false))
        #expect(update.arguments == ["wineboot", "-u"])
        #expect(update.environment["WINEARCH"] == nil)
    }
}

@Test func theSetupStaysOutOfTheDockAndLogsToTheInstallLog() throws {
    try withBottle { installer in
        let setup = installer.locations.prefix.appending(path: "drive_c/setup.exe")
        let command = try installer.engineWine.command(for: .setup(executable: setup, log: installer.setupLog))
        #expect(command.loader == installer.engine.layout.wine)
        #expect(command.workingDirectory == setup.parent)
        #expect(command.log == installer.locations.log)
        for key in ["WINE_MAC_NO_DOCK", "WINE_MAC_NO_MINIMIZE", "WINE_MAC_ALWAYS_TOP"] {
            #expect(command.environment[key] == "1")
        }
    }
}

@Test func onlyAnExplicitOptInStartsTheLauncherWithDiscordRPCEnabled() throws {
    try withBottle { installer in
        let wine = installer.engineWine
        let plan = LaunchPlan.launcher(executable: installer.locations.prefix.appending(path: "obs_launcher.exe"))
        let key = "WINE_MAC_DISCORD_RPC"
        try Files.write("DISCORD_RPC=0\nexport DISCORD_RPC='1' # share activity\n", to: installer.locations.config)
        #expect(try wine.command(for: plan).environment[key] == "1")
        #expect(try wine.command(for: .registry(["add"])).environment[key] == nil)

        var switched = try wine.command(for: plan).environment
        try Settings(installer.locations).apply(to: &switched, engine: .mach9v040)
        #expect(switched[key] == nil)

        for value in ["0", "invalid", ""] {
            try Files.write("DISCORD_RPC=1\nDISCORD_RPC=\(value)\n", to: installer.locations.config)
            #expect(try wine.command(for: plan).environment[key] == nil)
        }
    }
}

@Test func theLauncherReadsTheUsersSettings() throws {
    try withBottle { installer in
        try Files.write("WINEDEBUG=+seh\n", to: installer.locations.config)
        let exe = installer.locations.prefix.appending(path: "drive_c/obs_launcher.exe")
        let command = try installer.engineWine.command(for: .launcher(executable: exe))
        #expect(command.environment["WINEDEBUG"] == "+seh")
        #expect(command.environment["WINE_MAC_LAUNCHER_VERSION"] == "1.2.3")
        // Check for Updates… opens the Dockless helper inside the installed app, not the app itself.
        #expect(command.environment["WINE_MAC_UPDATE_APP"]
            == installer.build.installedApp.appending(path: "Contents/Helpers/Obsidian Games Helper.app").path)
        // So does Clear Data…, under its own name so an older helper never gets the button.
        #expect(command.environment["WINE_MAC_CLEAR_DATA_APP"] == command.environment["WINE_MAC_UPDATE_APP"])
        #expect(command.log == installer.locations.wineLog)
        // Without the launcher's own app, Wine starts from the bottle.
        #expect(command.loader == installer.engine.layout.wine)
        #expect(command.environment["WINE_MAC_APP_BUNDLE"] == installer.locations.bottle.path)
    }
}
