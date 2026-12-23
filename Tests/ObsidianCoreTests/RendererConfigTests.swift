import Foundation
import Testing
@testable import ObsidianCore

private let marker = "# written by Obsidian Games on Mac (launch.sh, MAX_FPS and GAME_HDR in config.conf)"

/// A game folder with ros64.exe in each of these subfolders ("" is the root).
private func withGame(_ folders: [String] = ["x64"], _ body: (Locations, URL) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil)
    let root = locations.game.appending(path: "RosOrigin")
    for folder in folders { try Files.write("game", to: root.appending(path: folder).appending(path: "ros64.exe")) }
    try body(locations, root)
}

private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

@Test func theSettingsBecomeTheRenderersConfig() throws {
    try withGame { locations, root in
        #expect(try RendererConfig.write(fps: "90", hdr: "1", in: locations) == RendererConfig.Result.written)
        let written = try text(root.appending(path: "x64/mtld3d.conf"))
        #expect(written == "\(marker)\ncolor.hdr.enable = true\npresent.maxFps = 90\n")
    }
}

@Test func hdrAndTheFrameCapAcceptTheirSpellings() throws {
    try withGame { locations, root in
        let conf = root.appending(path: "x64/mtld3d.conf")
        for hdr in ["1", "y", "yes", "true", "on"] {
            _ = try RendererConfig.write(fps: "60", hdr: hdr, in: locations)
            let written = try text(conf)
            #expect(written.contains("color.hdr.enable = true\n"), "HDR \(hdr)")
        }
        for hdr in ["0", "", "no", "TRUE", "2"] {
            _ = try RendererConfig.write(fps: "60", hdr: hdr, in: locations)
            let written = try text(conf)
            #expect(written.contains("color.hdr.enable = false\n"), "HDR \(hdr)")
        }
        // 0, or anything that is not a whole number, matches the display.
        for fps in ["0", "", "-30", "60.5", "sixty"] {
            _ = try RendererConfig.write(fps: fps, hdr: "0", in: locations, refreshRate: 144)
            let written = try text(conf)
            #expect(written.hasSuffix("present.maxFps = 144\n"), "FPS \(fps)")
        }
    }
}

// The game must never run without a cap, also on a machine with no display.
@Test func matchingTheRealDisplayStillWritesACap() throws {
    try withGame { locations, root in
        _ = try RendererConfig.write(fps: "0", hdr: "0", in: locations)
        let written = try text(root.appending(path: "x64/mtld3d.conf"))
        #expect(written.contains(/\npresent\.maxFps = [1-9][0-9]*\n$/))
    }
}

@Test func everyCopyOfTheGameGetsTheConfig() throws {
    try withGame(["", "x64", "beta"]) { locations, root in
        try Files.write("not the game", to: root.appending(path: "tools/readme.txt"))
        try Files.write("hidden", to: root.appending(path: ".cache/ros64.exe"))
        #expect(try RendererConfig.write(fps: "60", hdr: "0", in: locations) == RendererConfig.Result.written)
        for folder in ["", "x64", "beta"] {
            #expect(root.appending(path: folder).appending(path: "mtld3d.conf").regularFile, "\(folder)")
        }
        #expect(!root.appending(path: "tools/mtld3d.conf").exists)
        #expect(!root.appending(path: ".cache/mtld3d.conf").exists)
    }
}

@Test func aConfigWeWroteIsUpdatedEvenFromAnOlderRelease() throws {
    try withGame { locations, root in
        let conf = root.appending(path: "x64/mtld3d.conf")
        try Files.write("# written by Obsidian Games on Mac (launch.sh, MAX_FPS in config.conf)\npresent.maxFps = 30\n", to: conf)
        #expect(try RendererConfig.write(fps: "120", hdr: "0", in: locations) == RendererConfig.Result.written)
        #expect(try text(conf) == "\(marker)\ncolor.hdr.enable = false\npresent.maxFps = 120\n")
    }
}

@Test func theUsersOwnConfigIsNeverReplaced() throws {
    try withGame(["x64", "beta"]) { locations, root in
        let own = root.appending(path: "x64/mtld3d.conf")
        try Files.write("present.maxFps = 144\n# \(marker)\n", to: own)
        let target = locations.home.appending(path: "my-renderer.conf")
        try Files.write("mine", to: target)
        let linked = root.appending(path: "beta/mtld3d.conf")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)

        #expect(try RendererConfig.write(fps: "60", hdr: "1", in: locations) == RendererConfig.Result.custom)
        #expect(try text(own) == "present.maxFps = 144\n# \(marker)\n")
        let theirs = try text(target)
        #expect(linked.isLink && theirs == "mine")
    }
    // One custom copy still lets the others follow the settings.
    try withGame(["x64", "beta"]) { locations, root in
        try Files.write("mine", to: root.appending(path: "x64/mtld3d.conf"))
        #expect(try RendererConfig.write(fps: "60", hdr: "1", in: locations) == RendererConfig.Result.custom)
        let written = try text(root.appending(path: "beta/mtld3d.conf"))
        #expect(written.hasPrefix(marker))
    }
}

@Test func withoutTheGameNothingIsWritten() throws {
    try withGame([]) { locations, root in
        #expect(try RendererConfig.write(fps: "60", hdr: "1", in: locations) == RendererConfig.Result.missing)
        try root.appending(path: "x64").makeDirectory()
        #expect(try RendererConfig.write(fps: "60", hdr: "1", in: locations) == RendererConfig.Result.missing)
        #expect(!root.appending(path: "x64/mtld3d.conf").exists)
    }
}

@Test func theLauncherIsToldWhenTheRendererConfigIsTheUsers() throws {
    try withGame { locations, root in
        try Files.write("MAX_FPS=75\nGAME_HDR=yes\n", to: locations.config)
        var env: [String: String] = [:]
        try Settings(locations).apply(to: &env, engine: "test")
        #expect(env["WINE_MAC_CUSTOM_MTLD3D"] == nil)
        let written = try text(root.appending(path: "x64/mtld3d.conf"))
        #expect(written == "\(marker)\ncolor.hdr.enable = true\npresent.maxFps = 75\n")

        try Files.write("mine", to: root.appending(path: "x64/mtld3d.conf"))
        try Settings(locations).apply(to: &env, engine: "test")
        #expect(env["WINE_MAC_CUSTOM_MTLD3D"] == "1")
    }
}
