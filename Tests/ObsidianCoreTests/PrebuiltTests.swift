import Foundation
import Testing
@testable import ObsidianCore

/// A patches folder with two ntdll patches and one win32u patch.
private func withPatches(_ body: (URL, URL) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let patches = scratch.appending(path: "patches")
    for name in ["001-ntdll-first.patch", "002-ntdll-second.patch", "003-win32u-other.patch", "README.md"] {
        try Files.write(name, to: patches.appending(path: name))
    }
    try body(patches, scratch)
}

/// Publishes `component` the way ComponentBuilder writes its VERSION.
private let cx = EngineDescriptor.cx26v030

private func provenance(_ component: Component) throws -> String {
    try #require(component.archive(for: cx)).provenance
}

private func build(_ component: Component, from patches: URL, in root: URL,
                   engine: String = cx.name) throws -> URL {
    let folder = root.appending(path: component.rawValue)
    let header = component == .mtld3d ? cx.renderer ?? ""
        : "\(component.rawValue).so: built for the \(engine) engine"
    try Files.write("\(header)\n\(try provenance(component))\npatches, in this order:\n"
                    + component.manifest(patches: patches) + "\n", to: folder.appending(path: "VERSION"))
    return folder
}

@Test func aComponentBuiltFromTodaysPatchesIsFresh() throws {
    try withPatches { patches, root in
        let ntdll = try build(.ntdll, from: patches, in: root)
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == nil)
        #expect(Component.ntdll.matches(ntdll, patches: patches, engine: cx))
        // Only the component's own patches count.
        try Files.write("edited", to: patches.appending(path: "003-win32u-other.patch"))
        try Files.write("new", to: patches.appending(path: "004-winemac-new.patch"))
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == nil)
    }
}

@Test func everyPatchChangeIsNamed() throws {
    try withPatches { patches, root in
        let ntdll = try build(.ntdll, from: patches, in: root)
        let first = patches.appending(path: "001-ntdll-first.patch")
        try Files.write("edited", to: first)
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "patches/001-ntdll-first.patch changed")
        try Files.write("001-ntdll-first.patch", to: first)

        try Files.write("new", to: patches.appending(path: "005-ntdll-third.patch"))
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "patches/005-ntdll-third.patch added")
        try FileManager.default.removeItem(at: patches.appending(path: "005-ntdll-third.patch"))

        try FileManager.default.moveItem(at: patches.appending(path: "002-ntdll-second.patch"),
                                         to: patches.appending(path: "006-ntdll-second.patch"))
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx)
            == "patches/006-ntdll-second.patch added, patches/002-ntdll-second.patch removed")
    }
}

@Test func aVersionFromAnotherBuildIsStale() throws {
    try withPatches { patches, root in
        let ntdll = try build(.ntdll, from: patches, in: root, engine: "cx-0.0.0-1")
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "built for another engine")

        let other = try provenance(.ntdll).replacingOccurrences(of: "athei/wine", with: "someone/wine")
        let version = ntdll.appending(path: "VERSION")
        _ = try build(.ntdll, from: patches, in: root)
        let text = try String(contentsOf: version, encoding: .utf8)
        try Files.write(text.replacingOccurrences(of: try provenance(.ntdll), with: other), to: version)
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "built from other sources")

        try Files.write(text.replacingOccurrences(of: "patches, in this order:\n", with: ""), to: version)
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "VERSION lists no patches")

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let swapped = lines.dropLast(3) + [lines[lines.count - 2], lines[lines.count - 3], ""]
        try Files.write(swapped.joined(separator: "\n"), to: version)
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "patches applied in another order")

        try FileManager.default.removeItem(at: version)
        #expect(Component.ntdll.staleness(ntdll, patches: patches, engine: cx) == "no VERSION")
    }
}

@Test func onlyTheRendererMayHaveNoPatches() throws {
    try withPatches { patches, root in
        let renderer = try build(.mtld3d, from: patches, in: root)
        #expect(try Component.mtld3d.manifest(patches: patches) == "  (none)")
        #expect(Component.mtld3d.staleness(renderer, patches: patches, engine: cx) == nil)

        let user32 = try build(.ntdll, from: patches, in: root)
        try FileManager.default.moveItem(at: user32, to: root.appending(path: "user32"))
        #expect(Component.user32.staleness(root.appending(path: "user32"), patches: patches, engine: cx) == "No patches for user32 in \(patches.path).")
    }
}

@Test func verifyNamesTheStaleComponentAndWhy() throws {
    let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let prebuilt = scratch.appending(path: "prebuilt"), patches = scratch.appending(path: "patches")
    try FileManager.default.copyItem(at: checkout.appending(path: "prebuilt"), to: prebuilt)
    try FileManager.default.copyItem(at: checkout.appending(path: "patches"), to: patches)
    // Republish the Wine components' VERSION so a patch still being edited in the checkout does not
    // fail this test. The renderer's is pinned by rendererHash, so it keeps the checkout's.
    for component in Component.all(for: cx) where component != .mtld3d {
        _ = try build(component, from: patches.appending(path: cx.folder), in: prebuilt.appending(path: cx.folder))
    }
    try Prebuilt.verify(prebuilt, patches: patches)

    let patch = try #require(try Component.winemac.patches(in: patches.appending(path: cx.folder)).first)
    try Files.write(try String(contentsOf: patch, encoding: .utf8) + "\n", to: patch)
    let error = #expect(throws: Failure.self) { try Prebuilt.verify(prebuilt, patches: patches) }
    #expect(error?.errorDescription == "cx26/winemac is out of date (patches/\(patch.lastPathComponent) changed); "
            + "run swift run ogbuild component cx26 winemac.")
}
