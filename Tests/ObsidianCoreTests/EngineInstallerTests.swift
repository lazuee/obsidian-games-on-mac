import CryptoKit
import Foundation
import Testing
@testable import ObsidianCore

private func sha256(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

@Test func onlyAnEngineThisAppUnpackedIsReplaced() throws {
    try withBottle { installer in
        let layout = installer.engine.layout
        try installer.checkEngineDestination()

        // A first boot that failed leaves Wine and its libraries without the stamp.
        try Files.removeFile(layout.stamp)
        try installer.checkEngineDestination()

        try Files.removeFile(layout.wine)
        let error = #expect(throws: Failure.self) { try installer.checkEngineDestination() }
        #expect(error?.errorDescription == "Cannot replace an unrecognized engine at \(layout.root.path).")
        #expect(layout.libraries.isDirectory)

        try FileManager.default.removeItem(at: layout.root)
        try installer.checkEngineDestination()
        try layout.root.makeDirectory()
        try installer.checkEngineDestination()
    }
}

@Test func anEngineLinkedElsewhereIsNeverReplaced() throws {
    try withBottle { installer in
        let layout = installer.engine.layout
        let elsewhere = installer.locations.home.appending(path: "my-wine")
        try FileManager.default.moveItem(at: layout.root, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: layout.root, withDestinationURL: elsewhere)
        #expect(throws: Failure.self) { try installer.checkEngineDestination() }
        #expect(layout.root.isLink && elsewhere.isDirectory)
    }
}

@Test func anOverrideAnOlderReleaseShippedIsRestored() throws {
    try withBottle(legacy: ["d3d9.dll": [sha256("old d3d9")], "winemetal.dll": [sha256("old winemetal")]]) { installer in
        let system32 = installer.locations.prefix.appending(path: "drive_c/windows/system32")
        let engine = installer.engine.layout.libraries.appending(path: "x86_64-windows")
        try Files.write("engine d3d9", to: engine.appending(path: "d3d9.dll"))
        try Files.write("engine winemetal", to: engine.appending(path: "winemetal.dll"))
        try Files.write("old d3d9", to: system32.appending(path: "d3d9.dll"))
        try Files.write("engine d3d9", to: system32.appending(path: "d3d9.dll.stock"))

        try installer.removeLegacyFiles()
        #expect(try text(system32.appending(path: "d3d9.dll")) == "engine d3d9")
        // Once both match the engine, the backup that older release made is redundant.
        #expect(!system32.appending(path: "d3d9.dll.stock").exists)
        // Nothing is added where an older release left nothing.
        #expect(!system32.appending(path: "winemetal.dll").exists)
    }
}

@Test func anOverrideTheUserChoseIsKept() throws {
    try withBottle(legacy: ["d3d9.dll": [sha256("old d3d9")], "winemetal.dll": [sha256("old winemetal")]]) { installer in
        let system32 = installer.locations.prefix.appending(path: "drive_c/windows/system32")
        let engine = installer.engine.layout.libraries.appending(path: "x86_64-windows")
        try Files.write("engine d3d9", to: engine.appending(path: "d3d9.dll"))
        try Files.write("engine winemetal", to: engine.appending(path: "winemetal.dll"))
        try Files.write("dxvk d3d9", to: system32.appending(path: "d3d9.dll"))
        try Files.write("my winemetal", to: system32.appending(path: "winemetal.dll"))
        try Files.write("stock d3d9", to: system32.appending(path: "d3d9.dll.stock"))

        try installer.removeLegacyFiles()
        #expect(try text(system32.appending(path: "d3d9.dll")) == "dxvk d3d9")
        #expect(try text(system32.appending(path: "winemetal.dll")) == "my winemetal")
        #expect(try text(system32.appending(path: "d3d9.dll.stock")) == "stock d3d9")

        // A restored override keeps a backup that is not the engine's own.
        try Files.write("old d3d9", to: system32.appending(path: "d3d9.dll"))
        try installer.removeLegacyFiles()
        #expect(try text(system32.appending(path: "d3d9.dll")) == "engine d3d9")
        #expect(try text(system32.appending(path: "d3d9.dll.stock")) == "stock d3d9")
    }
}

@Test func onlyTheConfigAnOlderReleaseWroteIsRemoved() throws {
    try withBottle(legacyConfig: sha256("dxgi.maxFrameRate = 60\n")) { installer in
        let config = installer.locations.support.appending(path: "dxvk.conf")
        try Files.write("dxgi.maxFrameRate = 30\n", to: config)
        try installer.removeLegacyFiles()
        #expect(try text(config) == "dxgi.maxFrameRate = 30\n")

        try Files.write("dxgi.maxFrameRate = 60\n", to: config)
        try installer.removeLegacyFiles()
        #expect(!config.exists)
    }
}

@Test func uninstallingRemovesTheOldConfigButNotTheUsers() throws {
    try withBottle(legacyConfig: sha256("ours\n")) { installer in
        let config = installer.locations.support.appending(path: "dxvk.conf")
        try Files.write("ours\n", to: config)
        try AppBundles.writeBottle(in: installer.locations, build: installer.build)
        try installer.with(FakeWine(installer.locations)).perform(.uninstall)
        #expect(!config.exists)
    }
    try withBottle(legacyConfig: sha256("ours\n")) { installer in
        let config = installer.locations.support.appending(path: "dxvk.conf")
        try Files.write("mine\n", to: config)
        try AppBundles.writeBottle(in: installer.locations, build: installer.build)
        try installer.with(FakeWine(installer.locations)).perform(.uninstall)
        #expect(try text(config) == "mine\n")
    }
}
