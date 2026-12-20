import Foundation
import Testing
@testable import ObsidianCore

private func withMach9Apps(_ body: (EngineWine, Build) throws -> Void) throws {
    try withBottle { cx in
        let build = Build.release(in: cx.locations.home, engine: .mach9v040, environment: [
            "WINE_MAC_RUN_other.exe": "/old/run", "WINE_MAC_RUN_agc.exe": "/old/guard",
            "WINEPRELOADERAPPNAME": "old name",
        ])
        let installer = try Installer(cx.locations, build)
        let layout = installer.engine.layout
        try Files.copy(cx.engine.layout.loader, to: layout.loader, mode: 0o755)
        try layout.wine.parent.makeDirectory()
        try Files.fm.createSymbolicLink(at: layout.wine, withDestinationURL: layout.loader)
        try Files.write("wolf", to: build.source.appending(path: "agc/agc.icns"))
        try Files.write("game", to: build.source.appending(path: "ros/ros.icns"))
        try AppBundles.install(in: installer.locations, build: build)
        #expect(AppBundles.missing(in: installer.locations, build: build).isEmpty)
        try body(EngineWine(engine: installer.engine, locations: installer.locations, build: build), cx.build)
    }
}

private func launch(_ wine: EngineWine) throws -> LaunchCommand {
    try wine.command(for: .launcher(executable: wine.locations.game.appending(path: "obs_launcher.exe")))
}

@Test func mach9RegistersTheSameAppsWithoutLinkingTheProvisionedLoaderIntoThem() throws {
    try withMach9Apps { wine, cx in
        let locations = wine.locations
        let command = try launch(wine)
        #expect(command.loader == locations.launcher.appending(path: "Contents/MacOS/obs_launcher.exe"))
        #expect(command.environment["WINE_MAC_APP_BUNDLE"] == locations.launcher.path)
        #expect(command.environment["WINE_MAC_RUN_other.exe"] == nil)
        for app in AppBundles.apps(in: locations, build: cx) {
            let exe = try #require(app.loader)
            let contents = app.path.appending(path: "Contents")
            let plist = try #require(NSDictionary(contentsOf: contents.appending(path: "Info.plist")))
            #expect(plist["CFBundleIdentifier"] as? String == app.id)
            #expect(plist["CFBundleName"] as? String == app.name)
            #expect(plist["OGWindowsExecutable"] as? String == exe)
            #expect(plist["OGWineEngine"] as? String == wine.engine.descriptor.id)
            let entry = contents.appending(path: "MacOS/\(exe)")
            #expect(command.environment["WINE_MAC_RUN_\(exe)"] == entry.path)
            #expect(entry.isLink && entry.physicalPath == contents.appending(path: "MacOS/run").physicalPath)
            #expect(!contents.appending(path: "MacOS/ntdll.so").isLink)
            let alias = wine.layout.wine.parent.appending(path: exe)
            #expect(alias.isLink && alias.physicalPath == wine.layout.loader.physicalPath)
        }
        #expect(Files.matches(wine.build.source.appending(path: "agc/agc.icns"),
                              locations.guardApp.appending(path: "Contents/Resources/agc.icns"), mode: 0o644))
        let registry = try wine.command(for: .registry(["query"]))
        #expect(!registry.environment.keys.contains { $0.hasPrefix("WINE_MAC_RUN_") })
        #expect(registry.environment["WINEPRELOADERAPPNAME"] == nil)
    }
}

@Test func aMissingAliasAndReplacedHelperAreSkippedUntilSync() throws {
    try withMach9Apps { wine, _ in
        let locations = wine.locations
        let alias = wine.layout.wine.parent.appending(path: "agc.exe")
        try Files.removeFile(alias)
        let run = HelperRole.shortcut.executable(in: locations.launcher)
        try Files.copy(wine.layout.loader, to: run, mode: 0o755)
        let missing = AppBundles.missing(in: locations, build: wine.build)
        #expect(missing.contains(locations.label(alias)) && missing.contains(locations.label(run)))
        let command = try launch(wine)
        #expect(command.loader == wine.layout.wine)
        #expect(command.environment["WINE_MAC_RUN_agc.exe"] == nil)
        #expect(command.environment["WINE_MAC_RUN_ros64.exe"] != nil)
        try AppBundles.install(in: locations, build: wine.build)
        #expect(AppBundles.missing(in: locations, build: wine.build).isEmpty)
        #expect(try launch(wine).environment["WINE_MAC_RUN_agc.exe"] != nil)
    }
}

@Test func aMissingPlistRequiresTheHelpersOwnLinkForRepair() throws {
    try withMach9Apps { wine, _ in
        let apps = AppBundles.apps(in: wine.locations, build: wine.build)
        let app = try #require(apps.first { $0.path == wine.locations.guardApp })
        try Files.removeFile(app.path.appending(path: "Contents/Info.plist"))
        try app.checkOwner()
        #expect(throws: Failure.self) { try app.checkOwner(removing: true) }
        let entry = app.path.appending(path: "Contents/MacOS/agc.exe")
        try Files.removeFile(entry)
        try Files.fm.createSymbolicLink(at: entry, withDestinationURL: wine.layout.wine)
        #expect(throws: Failure.self) { try app.checkOwner() }
    }
}

@Test func aForeignFileAtTheAliasPathIsNotReplaced() throws {
    try withMach9Apps { wine, _ in
        let alias = wine.layout.wine.parent.appending(path: "ros64.exe")
        try Files.write("unrelated", to: alias)
        #expect(throws: Failure.self) { try AppBundles.install(in: wine.locations, build: wine.build) }
        #expect(try String(contentsOf: alias, encoding: .utf8) == "unrelated")
        #expect(try launch(wine).environment["WINE_MAC_RUN_ros64.exe"] == nil)
    }
}

@Test func switchingEnginesRebuildsShortcutsWithoutChangingMach9sLoader() throws {
    try withMach9Apps { wine, cx in
        let original = try Files.sha256(wine.layout.loader)
        let locations = wine.locations.using(.cx26v030)
        try AppBundles.install(in: locations, build: cx)
        #expect(AppBundles.missing(in: locations, build: cx).isEmpty)
        #expect(!locations.guardApp.appending(path: "Contents/MacOS/agc.exe").isLink)
        #expect(try launch(wine).loader == wine.layout.wine)
        #expect(try launch(wine).environment["WINE_MAC_RUN_agc.exe"] == nil)
        try AppBundles.install(in: wine.locations, build: wine.build)
        #expect(AppBundles.missing(in: wine.locations, build: wine.build).isEmpty)
        #expect(try Files.sha256(wine.layout.loader) == original)
    }
}
