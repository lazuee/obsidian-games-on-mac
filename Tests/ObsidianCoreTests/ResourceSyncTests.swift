import Foundation
import Testing
@testable import ObsidianCore

/// A release whose prebuilt and scripts are already mirrored into a bottle under a temporary home.
private func withMirror(_ body: (Locations, Build) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let root = scratch.resolvingSymlinksInPath()
    let locations = Locations(environment: [:], home: root.appending(path: "home"), userCache: nil, engines: .fixed)
    let build = Build.release(in: root)
    try Files.write("patched", to: build.prebuilt.appending(path: "ntdll/ntdll.so"))
    try Files.write("#!/bin/bash\n", to: build.source.appending(path: "scripts/bundle-command.sh"))
    try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                          ofItemAtPath: build.source.appending(path: "scripts/bundle-command.sh").path)
    try ResourceSync.apply(in: locations, from: build)
    #expect(ResourceSync.drift(in: locations, from: build).isEmpty)
    try body(locations, build)
}

@Test func changedContentAndModesAreListedAndSynced() throws {
    try withMirror { locations, build in
        let script = locations.resources.appending(path: "scripts/bundle-command.sh")
        #expect(script.permissions == 0o755)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: script.path)
        try Files.write("stock", to: locations.resources.appending(path: "prebuilt/ntdll/ntdll.so"))
        #expect(ResourceSync.drift(in: locations, from: build) == ["prebuilt/ntdll/ntdll.so", "scripts/bundle-command.sh"])

        try ResourceSync.apply(in: locations, from: build)
        #expect(ResourceSync.drift(in: locations, from: build).isEmpty)
        #expect(script.permissions == 0o755)
    }
}

@Test func finderLeftoversAreNotDrift() throws {
    try withMirror { locations, build in
        try Files.write("", to: locations.resources.appending(path: "scripts/.DS_Store"))
        try Files.write("", to: build.source.appending(path: "prebuilt/.DS_Store"))
        #expect(ResourceSync.drift(in: locations, from: build).isEmpty)
    }
}

@Test func anAppWithoutResourcesIsListedAndCannotBeSynced() throws {
    try withMirror { locations, build in
        try FileManager.default.removeItem(at: build.source.appending(path: "scripts"))
        #expect(ResourceSync.drift(in: locations, from: build) == ["scripts"])
        let error = #expect(throws: Failure.self) { try ResourceSync.apply(in: locations, from: build) }
        #expect(error?.errorDescription == "Missing app resources: \(build.source.appending(path: "scripts").path)")
        // The bottle's copy stays until a working app replaces it.
        #expect(locations.resources.appending(path: "scripts/bundle-command.sh").regularFile)
    }
}

@Test func theBottlesOwnHelperHasNothingToMirror() throws {
    try withMirror { locations, release in
        let bottle = Build(checkout: false, source: locations.resources, prebuilt: release.prebuilt,
                           patches: release.patches, tool: locations.writer, engines: release.engines,
                           version: release.version, buildNumber: release.buildNumber,
                           installedApp: release.installedApp, environment: [:])
        try Files.write("stock", to: locations.resources.appending(path: "prebuilt/ntdll/ntdll.so"))
        #expect(ResourceSync.drift(in: locations, from: bottle).isEmpty)
        try ResourceSync.apply(in: locations, from: bottle)
        let ntdll = try String(contentsOf: locations.resources.appending(path: "prebuilt/ntdll/ntdll.so"), encoding: .utf8)
        #expect(ntdll == "stock")
    }
}

@Test func copiedScriptsJoinTheOthersWithTheirModes() throws {
    try withMirror { locations, build in
        let extra = locations.home.appending(path: "launch.sh")
        try Files.write("#!/bin/bash\n", to: extra)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: extra.path)
        try ResourceSync.copyScripts([extra], in: locations)
        let copied = locations.resources.appending(path: "scripts/launch.sh")
        #expect(copied.regularFile && copied.permissions == 0o700)
        #expect(locations.resources.appending(path: "scripts/bundle-command.sh").regularFile)
        // Not part of the app, so the next Sync lists and removes it.
        #expect(ResourceSync.drift(in: locations, from: build) == ["scripts/launch.sh"])
    }
}
