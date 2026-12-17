import Foundation
import Testing
@testable import ObsidianCore

// A two-file engine in a temporary directory, never the real bottle.

private func put(_ text: String, _ file: URL, mode: Int = 0o644) throws {
    try Files.write(text, to: file)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
}

private func read(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

private func withEngine(_ body: (Engine) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let root = scratch.resolvingSymlinksInPath()
    let layout = EngineLayout(root: root.appending(path: "engine"))
    let prebuilt = root.appending(path: "prebuilt")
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
    try body(Engine(descriptor, root: layout.root, prebuilt: prebuilt))
}

private extension Engine {
    var dll: URL { layout.libraries.appending(path: "x86_64-windows/a.dll") }
    var so: URL { layout.libraries.appending(path: "x86_64-unix/b.so") }
}

@Test func patchKeepsTheOriginalAndInstallsTheReplacement() throws {
    try withEngine { engine in
        #expect(engine.unpatched() == [engine.dll, engine.so])
        try engine.patch()
        // A second patch, as on every sync, must not back up a patched file.
        try engine.patch()
        #expect(engine.unpatched().isEmpty)
        #expect(try read(engine.dll) == "MZ patched dll")
        #expect(try read(engine.dll.appendingPathExtension("stock")) == "MZ stock dll")
        #expect(engine.so.permissions == 0o755)
        // A patched file is judged by its backup, so only the stamp is missing.
        #expect(engine.issue == engine.layout.stamp)
        try engine.writeStamp()
        #expect(engine.issue == nil)
    }
}

@Test func patchChangesNothingWhenAnOriginalDiffers() throws {
    try withEngine { engine in
        try put("MZ someone else's dll", engine.dll)
        #expect(throws: Failure.self) { try engine.patch() }
        #expect(try read(engine.so) == "stock so")
        #expect(!engine.so.appendingPathExtension("stock").exists)
        try engine.writeStamp()
        #expect(engine.issue == engine.dll)
    }
}

@Test func issueNamesALoaderThatIsNotTheEngines() throws {
    try withEngine { engine in
        try engine.writeStamp()
        try put("another loader", engine.layout.loader, mode: 0o755)
        #expect(engine.issue == engine.layout.loader)
    }
}

@Test func aPatchedFileWithoutItsBackupCannotBeRestored() throws {
    try withEngine { engine in
        try engine.patch()
        try engine.writeStamp()
        try Files.removeFile(engine.dll.appendingPathExtension("stock"))
        #expect(engine.unpatched() == [engine.dll])
        #expect(engine.issue == engine.dll)
        #expect(throws: Failure.self) { try engine.patch() }
    }
}
