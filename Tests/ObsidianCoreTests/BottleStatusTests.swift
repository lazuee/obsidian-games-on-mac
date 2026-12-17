import Foundation
import Testing
@testable import ObsidianCore

// A two-file engine, patched into a bottle under a temporary home.

private func put(_ text: String, _ file: URL, mode: Int = 0o644) throws {
    try Files.write(text, to: file)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
}

private func withBottle(_ body: (Installer) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let home = scratch.resolvingSymlinksInPath()
    let locations = Locations(environment: [:], home: home, userCache: nil)
    let layout = locations.engine
    let prebuilt = Build.release(in: home).prebuilt
    try put("wine", layout.wine, mode: 0o755)
    try put("wineserver", layout.server, mode: 0o755)
    try put("loader", layout.loader, mode: 0o755)
    try put("MZ stock dll", layout.libraries.appending(path: "x86_64-windows/a.dll"))
    try put("stock so", layout.libraries.appending(path: "x86_64-unix/b.so"), mode: 0o755)
    try put("MZ patched dll", prebuilt.appending(path: "a/a.dll"))
    try put("patched so", prebuilt.appending(path: "b/b.so"))
    let url = URL(string: "https://example.invalid/engine.tar.xz")!
    let descriptor = EngineDescriptor(
        name: "test", title: "Test", sha256: "archive", loaderHash: try Files.sha256(layout.loader), layout: "1",
        renderer: "", rendererHash: "", legacyConfig: "", url: url, alternate: url, bytes: 0,
        files: [
            .init(source: "a/a.dll", target: "x86_64-windows/a.dll", mode: 0o644,
                  stock: try Files.sha256(layout.libraries.appending(path: "x86_64-windows/a.dll"))),
            .init(source: "b/b.so", target: "x86_64-unix/b.so", mode: 0o755,
                  stock: try Files.sha256(layout.libraries.appending(path: "x86_64-unix/b.so"))),
        ],
        legacy: [:])
    let kernel = locations.prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
    try kernel.parent.makeDirectory()
    try peImage(machine: 0x8664, characteristics: 0x2022, magic: 0x20b).write(to: kernel)
    let installer = try Installer(locations, .release(in: home, engine: descriptor))
    try installer.engine.patch()
    try installer.engine.writeStamp()
    try body(installer)
}

private extension Installer {
    var dll: URL { engine.layout.libraries.appending(path: "x86_64-windows/a.dll") }
}

@Test func aPatchedEngineIsUsableAndNamesMissingAppsByOneRule() throws {
    try withBottle { installer in
        let status = installer.status()
        #expect(status.engine)
        #expect(status.patches == .update)
        #expect(status.unpatched.contains("Missing: bottle.app/Contents/Info.plist"))
        #expect(status.unpatched.contains("Missing: ROS Origin.app/Contents/Info.plist"))
    }
}

@Test func aNewerPrebuiltFileNeedsASync() throws {
    try withBottle { installer in
        try put("MZ newer dll", installer.build.prebuilt.appending(path: "a/a.dll"))
        let status = installer.status()
        #expect(!status.engine)
        #expect(status.patches == .update)
        #expect(status.unpatched.contains("wine/lib/wine/x86_64-windows/a.dll"))
    }
}

@Test func aPatchedFileWithoutItsBackupIsListedOnce() throws {
    try withBottle { installer in
        try Files.removeFile(installer.dll.appendingPathExtension("stock"))
        let status = installer.status()
        #expect(status.patches == .engine)
        #expect(status.unpatched.filter { $0 == "wine/lib/wine/x86_64-windows/a.dll" }.count == 1)
    }
}
