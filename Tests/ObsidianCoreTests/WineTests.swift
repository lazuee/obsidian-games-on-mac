import Foundation
import Testing
@testable import ObsidianCore

private extension Installer {
    var setupLog: URL { locations.build.appending(path: "game-setup.log") }
}

@Test func everyPlanInheritsTheBuildEnvironmentWithoutStrayWineSettings() throws {
    try withBottle { installer in
        let inherited = ["KEEP": "1", "DOTNET_ROOT": "/dotnet", "WINEARCH": "win32", "WINELOADER": "/other/wine",
                         "OG_SUPPORT": "/elsewhere"]
        let build = Build.release(in: installer.locations.home, engine: installer.engine.descriptor,
                                  environment: inherited)
        let wine = Wine(engine: installer.engine, locations: installer.locations, build: build)
        let plans: [LaunchPlan] = [.registry(["add"]), .boot(prefix: installer.locations.prefix, fresh: false),
                                   .setup(executable: installer.locations.prefix.appending(path: "setup.exe"),
                                          log: installer.setupLog),
                                   .launcher(executable: installer.locations.prefix.appending(path: "obs_launcher.exe"))]
        for plan in plans {
            let env = try wine.command(for: plan).environment
            #expect(env["KEEP"] == "1")
            #expect(env["DOTNET_ROOT"] == nil && env["WINEARCH"] == nil && env["WINELOADER"] == nil)
            #expect(env["OG_SUPPORT"] == installer.locations.support.path)
            #expect(env["WINEPREFIX"] == installer.locations.prefix.path)
        }
    }
}
