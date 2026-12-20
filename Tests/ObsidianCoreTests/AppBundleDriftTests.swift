import Foundation
import Testing
@testable import ObsidianCore

/// The generated apps, installed with the game's icon, then changed by `change`.
/// Returns what the Out of sync list shows for them.
private func drift(after change: (Locations, Build) throws -> Void) throws -> [String] {
    var result: [String] = []
    try withBottle { installer in
        let locations = installer.locations, build = installer.build
        try Files.write("game icon", to: build.source.appending(path: "ros/ros.icns"))
        try AppBundles.install(in: locations, build: build)
        #expect(AppBundles.missing(in: locations, build: build).isEmpty)
        try change(locations, build)
        result = AppBundles.missing(in: locations, build: build)
    }
    return result
}

private func editPlist(_ app: URL, _ edit: (NSMutableDictionary) -> Void) throws {
    let file = app.appending(path: "Contents/Info.plist")
    let plist = try #require(NSMutableDictionary(contentsOf: file))
    edit(plist)
    try plist.write(to: file)
}

@Test func aChangedKeyNamesTheAppAndTheKey() throws {
    #expect(try drift { locations, _ in
        try editPlist(locations.gameApp) { $0["CFBundleShortVersionString"] = "0.0.0" }
    } == ["App metadata: ROS Origin.app/Contents/Info.plist CFBundleShortVersionString"])
    // The same value with another type is still a change.
    #expect(try drift { locations, _ in
        try editPlist(locations.gameApp) { $0["LSSupportsGameMode"] = "true" }
    } == ["App metadata: ROS Origin.app/Contents/Info.plist LSSupportsGameMode"])
}

@Test func onlyKeysThisAppManagesCountAsExtra() throws {
    #expect(try drift { locations, _ in
        try editPlist(locations.launcher) {
            $0["LSSupportsGameMode"] = true
            $0["SomeoneElsesKey"] = "kept"
        }
    } == ["App metadata: Obsidian Games.app/Contents/Info.plist LSSupportsGameMode"])
}

@Test func aMissingPlistIsReportedOnce() throws {
    #expect(try drift { locations, _ in
        try Files.removeFile(locations.guardApp.appending(path: "Contents/Info.plist"))
    } == ["Missing: AlphaGuard.app/Contents/Info.plist"])
}

@Test func aReplacedHelperIsReportedForTheBottleAndTheApps() throws {
    #expect(try drift { locations, _ in
        try Files.write("other", to: locations.writer)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locations.writer.path)
    } == ["bottle.app/Contents/MacOS/bottle"])
    #expect(try drift { locations, _ in
        try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                              ofItemAtPath: locations.gameApp.appending(path: "Contents/MacOS/run").path)
    } == ["ROS Origin.app/Contents/MacOS/run"])
}

@Test func aLoaderThatIsNoLongerTheEnginesIsReported() throws {
    #expect(try drift { locations, _ in
        let loader = locations.gameApp.appending(path: "Contents/MacOS/ros64.exe")
        try Files.removeFile(loader)
        try Files.copy(locations.writer, to: loader, mode: 0o755)
    } == ["ROS: Origin: Wine loader"])
}

@Test func aSymlinkToTheEngineIsNotAnAppLoaderCopy() throws {
    #expect(try drift { locations, _ in
        let entry = locations.guardApp.appending(path: "Contents/MacOS/agc.exe")
        try Files.removeFile(entry)
        try Files.fm.createSymbolicLink(at: entry, withDestinationURL: locations.engine.loader)
    } == ["AlphaGuard: Wine loader"])
}

@Test func aLinkThatPointsElsewhereIsReported() throws {
    #expect(try drift { locations, _ in
        let link = locations.guardApp.appending(path: "Contents/Resources/prefix")
        try Files.removeFile(link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: locations.home)
    } == ["AlphaGuard.app/Contents/Resources/prefix"])
}

@Test func aChangedIconIsReported() throws {
    #expect(try drift { _, build in
        try Files.write("new game icon", to: build.source.appending(path: "ros/ros.icns"))
    } == ["ROS Origin.app/Contents/Resources/ros.icns"])
}
