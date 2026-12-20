import Foundation
import Testing
@testable import ObsidianCore

private let home = URL(filePath: "/tmp/og-layout")
private let checkout = home.appending(path: "checkout")
private let bottleResources = Locations(environment: [:], home: home, userCache: nil, engines: .fixed).resources

private func layout(_ path: String, root: URL? = checkout) -> ExecutableLayout {
    ExecutableLayout(executable: home.appending(path: path), checkoutRoot: root, bottleResources: bottleResources)
}

@Test func relocatedAppsUseTheirOwnHelperAndResources() {
    let contents = home.appending(path: "Moved.app/Contents")
    for name in ["ObsidianGames", "ogctl", "renamed"] {
        let app = layout("Moved.app/Contents/MacOS/\(name)")
        #expect(!app.checkout)
        #expect(app.source == contents.appending(path: "Resources"))
        #expect(app.ogctl == contents.appending(path: "MacOS/ogctl"))
        #expect(app.tool == app.ogctl)
    }
}

@Test func theHelperAppUsesTheAppsHelperAndResources() {
    let helper = layout("Moved.app/Contents/Helpers/Obsidian Games Helper.app/Contents/MacOS/ObsidianHelper")
    let contents = home.appending(path: "Moved.app/Contents")
    #expect(!helper.checkout)
    #expect(helper.source == contents.appending(path: "Resources"))
    #expect(helper.ogctl == contents.appending(path: "MacOS/ogctl"))
}

@Test func theBottleCopiesItselfWhileShortcutsReadTheBottlesResources() {
    let writer = layout("Moved.app/Contents/MacOS/bottle")
    #expect(writer.tool == home.appending(path: "Moved.app/Contents/MacOS/bottle"))
    #expect(writer.source == home.appending(path: "Moved.app/Contents/Resources"))
    let shortcut = layout("Shortcut.app/Contents/MacOS/run")
    #expect(shortcut.source == bottleResources)
    #expect(shortcut.tool == shortcut.ogctl)
}

@Test func onlyUnbundledDebugToolsUseTheCheckoutRoot() {
    let debug = layout("build/debug/ogctl")
    #expect(debug.checkout && debug.source == checkout)
    #expect(debug.ogctl == home.appending(path: "build/debug/ogctl"))
    #expect(layout("build/debug/run").source == bottleResources)
    #expect(layout("build/release/ogctl", root: nil).source == home.appending(path: "build/Resources"))
}

private func withApps(_ body: (Locations, Build) throws -> Void) throws {
    try withBottle { installer in
        let locations = installer.locations, build = installer.build
        try AppBundles.install(in: locations, build: build)
        try body(locations, build)
    }
}

@Test func generatedAppsDeclareAndInstallTheExpectedExecutables() throws {
    try withApps { locations, build in
        #expect(locations.writer == locations.bottle.appending(path: "Contents/MacOS/bottle"))
        for app in [locations.bottle, locations.launcher, locations.gameApp, locations.guardApp] {
            let name = app == locations.bottle ? "bottle" : "run"
            let plist = try #require(NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")))
            #expect(plist["CFBundleExecutable"] as? String == name)
            #expect(Files.matches(build.tool, app.appending(path: "Contents/MacOS/\(name)"), mode: 0o755))
        }
        #expect(AppBundles.missing(in: locations, build: build).isEmpty)
    }
}

@Test func repairRecognizesOnlyTheExpectedHelperWhenThePlistIsMissing() throws {
    try withApps { locations, build in
        // An intact Wine engine would identify the bottle even without its helper.
        try Files.removeFile(locations.engine.wine)
        let bottle = AppBundles.bottle(in: locations, build: build)
        for app in [bottle] + AppBundles.apps(in: locations, build: build) {
            try Files.removeFile(app.path.appending(path: "Contents/Info.plist"))
            try app.checkOwner()
            #expect(throws: Failure.self) { try app.checkOwner(removing: true) }

            let bin = app.path.appending(path: "Contents/MacOS")
            let name = app.path == locations.bottle ? "bottle" : "run"
            try Files.fm.moveItem(at: bin.appending(path: name), to: bin.appending(path: "ogctl"))
            #expect(throws: Failure.self) { try app.checkOwner() }
        }
    }
}
