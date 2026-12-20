import Foundation
@testable import ObsidianCore

// A two-file engine, patched into a bottle under a temporary home.

private func put(_ text: String, _ file: URL, mode: Int = 0o644) throws {
    try Files.write(text, to: file)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
}

/// An installer whose bottle holds a patched two-file engine and an x86_64
/// prefix, under a temporary home.
/// `legacy` and `legacyConfig` name what older releases left in the bottle, by SHA-256.
func withBottle(legacy: [String: [String]] = [:], legacyConfig: String = "",
                _ body: (Installer) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let home = scratch.resolvingSymlinksInPath()
    let locations = Locations(environment: [:], home: home, userCache: nil, engines: .fixed)
    let layout = locations.engine
    let prebuilt = Build.release(in: home).prebuilt(for: .cx26v030)
    try put("wine", layout.wine, mode: 0o755)
    try put("wineserver", layout.server, mode: 0o755)
    try put("loader", layout.loader, mode: 0o755)
    // The generated apps link to ntdll beside the loader and copy the build's helper.
    try put("ntdll", layout.loader.parent.appending(path: "ntdll.so"))
    try put("helper", Build.release(in: home).tool, mode: 0o755)
    try put("#!/bin/bash\n", Build.release(in: home).source.appending(path: "scripts/build.sh"), mode: 0o755)
    try put("MZ stock dll", layout.libraries.appending(path: "x86_64-windows/a.dll"))
    try put("stock so", layout.libraries.appending(path: "x86_64-unix/b.so"), mode: 0o755)
    try put("MZ patched dll", prebuilt.appending(path: "a/a.dll"))
    // Prebuilt files pass the release checks: magic bytes and an empty mtld3d manifest.
    let so = prebuilt.appending(path: "b/b.so")
    try so.parent.makeDirectory()
    try Data([0xcf, 0xfa, 0xed, 0xfe] + Array("patched so".utf8)).write(to: so)
    try put("", prebuilt.appending(path: "mtld3d/SHA256SUMS"))
    try put("test\n", prebuilt.appending(path: "mtld3d/VERSION"))
    let url = URL(string: "https://example.invalid/engine.tar.xz")!
    let descriptor = EngineDescriptor(
        name: "test", title: "Test", sha256: "archive", loaderHash: try Files.sha256(layout.loader), layout: "1",
        renderer: "test", rendererHash: try Files.sha256(prebuilt.appending(path: "mtld3d/SHA256SUMS")), legacyConfig: legacyConfig, url: url, alternate: url, bytes: 0,
        files: [
            .init(source: "a/a.dll", target: "x86_64-windows/a.dll", mode: 0o644,
                  stock: try Files.sha256(layout.libraries.appending(path: "x86_64-windows/a.dll"))),
            .init(source: "b/b.so", target: "x86_64-unix/b.so", mode: 0o755,
                  stock: try Files.sha256(layout.libraries.appending(path: "x86_64-unix/b.so"))),
        ],
        legacy: legacy, id: EngineDescriptor.cx26v030.id,
        folder: EngineDescriptor.cx26v030.folder, installFolder: EngineDescriptor.cx26v030.installFolder)
    let kernel = locations.prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
    try kernel.parent.makeDirectory()
    try peImage(machine: 0x8664, characteristics: 0x2022, magic: 0x20b).write(to: kernel)
    let installer = try Installer(locations, .release(in: home, engine: descriptor))
    try installer.engine.patch()
    try installer.engine.writeStamp()
    try body(installer)
}

extension Locations {
    /// The folder of the test bottle's engine, which stands in for CrossOver's.
    var engine: EngineLayout { engine(for: .cx26v030) }
}
