import Foundation
import Testing
@testable import ObsidianCore

/// Every test installs into its own temporary home.
private func withHome(_ body: (URL, Installer) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try root.makeDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.resolvingSymlinksInPath()
    let installer = try Installer(Locations(environment: [:], home: home, userCache: nil, engines: .fixed), .release(in: home))
    try body(home, installer)
}

private func put(_ text: String, _ file: URL) throws {
    try file.parent.makeDirectory()
    try Data(text.utf8).write(to: file)
}

@Test func anEmptyHomeHasNoEngineAndNoGame() throws {
    try withHome { _, installer in
        let status = installer.status()
        #expect(!status.engine)
        #expect(!status.game)
        #expect(!status.server)
        #expect(!status.ready)
    }
}

@Test func uninstallRemovesOnlyTheSupportFolder() throws {
    try withHome { home, installer in
        let locations = installer.locations
        let plist = locations.bottle.appending(path: "Contents/Info.plist")
        try plist.parent.makeDirectory()
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": BundleInfo.bottleID],
                                           format: .xml, options: 0).write(to: plist)
        try put("1.0\n", locations.ready)
        try put("MAX_FPS=60\n", locations.config)
        let neighbour = locations.support.parent.appending(path: "Other App/keep.txt")
        try put("keep", neighbour)

        try installer.perform(.uninstall)

        #expect(!locations.support.exists)
        #expect(neighbour.exists)
        #expect(home.appending(path: "Library").isDirectory)
    }
}

@Test func configureNeedsAnInstalledEngine() throws {
    try withHome { _, installer in
        let error = #expect(throws: Failure.self) { try installer.perform(.configure) }
        #expect(error?.errorDescription == "Install the Wine engine first.")
        #expect(!installer.locations.prefix.exists)
    }
}

/// An app another program put where the game's app belongs.
private func claim(_ app: URL) throws {
    let plist = app.appending(path: "Contents/Info.plist")
    try plist.parent.makeDirectory()
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.other"],
                                       format: .xml, options: 0).write(to: plist)
}

@Test func anInstallRefusesToOverwriteAnotherApp() throws {
    try withHome { _, installer in
        try claim(installer.locations.gameApp)
        let error = #expect(throws: Failure.self) { try installer.perform(.configure) }
        #expect(error?.errorDescription?.hasPrefix("Cannot update an unrecognized app") == true)
    }
}

@Test func clearingShadersLeavesTheAppsAlone() throws {
    try withHome { _, installer in
        try claim(installer.locations.gameApp)
        let shaders = installer.locations.cache.appending(path: "d3dcompiler")
        try shaders.makeDirectory()

        let status = try installer.perform(.clearShaders)

        #expect(!shaders.exists)
        #expect(installer.locations.gameApp.exists)
        #expect(!status.engine)
    }
}

@Test func uninstallRefusesABottleItDoesNotOwn() throws {
    try withHome { _, installer in
        try claim(installer.locations.bottle)
        let error = #expect(throws: Failure.self) { try installer.perform(.uninstall) }
        #expect(error?.errorDescription?.hasPrefix("Cannot remove an unrecognized app") == true)
        #expect(installer.locations.bottle.exists)
    }
}
