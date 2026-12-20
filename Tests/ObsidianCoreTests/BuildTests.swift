import Foundation
import Testing
@testable import ObsidianCore

extension Build {
    /// A release whose app sits under `root`, so nothing comes from the test process.
    static func release(in root: URL, checkout: Bool = false, engine: EngineDescriptor = .cx26v030,
                        environment: [String: String] = [:]) -> Build {
        let app = root.appending(path: "Obsidian Games.app/Contents")
        let source = app.appending(path: "Resources")
        return Build(checkout: checkout, source: source, prebuilt: source.appending(path: "prebuilt"),
                     patches: source.appending(path: "patches"), tool: app.appending(path: "MacOS/ogctl"),
                     engines: EngineCatalog(engines: [engine], system: engine.systems.from, rosetta: true),
                     version: "1.2.3", buildNumber: "1.2.3", installedApp: root.appending(path: "Installed.app"),
                     environment: environment)
    }
}

private func withRoot(_ body: (URL, Locations) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let root = scratch.resolvingSymlinksInPath()
    try body(root, Locations(environment: [:], home: root.appending(path: "home"), userCache: nil, engines: .fixed))
}

@Test func aReleaseMirrorsItsResourcesIntoTheBottle() throws {
    try withRoot { root, locations in
        let build = Build.release(in: root)
        try Files.write("patched", to: build.prebuilt.appending(path: "ntdll/ntdll.so"))
        try Files.write("echo", to: build.source.appending(path: "scripts/bundle-command.sh"))
        try locations.resources.makeDirectory()
        try Files.write("old", to: locations.resources.appending(path: "scripts/removed.sh"))

        #expect(ResourceSync.drift(in: locations, from: build)
                == ["prebuilt/ntdll/ntdll.so", "scripts/removed.sh", "scripts/bundle-command.sh"])
        try ResourceSync.apply(in: locations, from: build)
        #expect(ResourceSync.drift(in: locations, from: build).isEmpty)
        #expect(!locations.resources.appending(path: "scripts/removed.sh").exists)
    }
}

@Test func aCheckoutLeavesTheBottlesResourcesAlone() throws {
    try withRoot { root, locations in
        let build = Build.release(in: root, checkout: true)
        try Files.write("patched", to: build.prebuilt.appending(path: "ntdll/ntdll.so"))

        #expect(ResourceSync.drift(in: locations, from: build).isEmpty)
        try ResourceSync.apply(in: locations, from: build)
        #expect(!locations.resources.exists)
    }
}

extension EngineCatalog {
    /// CrossOver alone, so a test's paths don't depend on the Mac running it.
    static let fixed = EngineCatalog(engines: [.cx26v030], system: MacOS(26, 0), rosetta: true)
}
