import Foundation
import ObsidianCore

struct ComponentBuilder {
    static let sdk = "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    let component: Component
    /// The engine whose files this build replaces.
    let target: EngineDescriptor
    /// The sources `target` pins for this component.
    let pin: SourceArchive
    let work: URL
    let manifest: String
    let downloads: URL
    let build: Build
    var tools = Tools()
    var name: String { component.rawValue }
    var source: URL { work.appending(path: "src-pristine") }
    var mingw: URL { work.appending(path: "mingw/bin") }
    var engine: EngineLayout { EngineLayout(root: work.appending(path: "engine")) }
    var destination: URL { prebuilt.appending(path: name) }
    var prebuilt: URL { build.prebuilt(for: target) }
    var patches: URL { build.patches(for: target) }
    var outputs: [EngineDescriptor.Patch] { component.outputs(of: target) }

    static func checkSDK(for component: Component, of target: EngineDescriptor) throws {
        if [.ntdll, .win32u].contains(component) || target.arch == .arm64, !URL(filePath: sdk).isDirectory {
            throw Failure("Needs the SDK at \(sdk) (Command Line Tools).")
        }
    }

    static func build(_ component: Component, of target: EngineDescriptor, perf: Bool, in locations: Locations,
                      from build: Build) async throws {
        guard !perf || component == .mtld3d else { throw Failure("--perf is only for mtld3d.") }
        guard Component.all(for: target).contains(component), let pin = component.archive(for: target) else {
            throw Failure("\(target.folder) has no \(component.rawValue) component.")
        }
        let manifest = try component.manifest(patches: build.patches(for: target))
        try checkSDK(for: component, of: target)
        let standard = locations.build.appending(path: "engine")
        let fallback = Files.fm.temporaryDirectory.appending(path: "obsidian-games-build")
        let root = Paths.path("OG_ENGINE_WORK", standard.path.contains(where: \.isWhitespace) ? fallback : standard)
        let work = root.appending(path: target.folder).appending(path: component.rawValue)
        guard !work.isLink, !work.path.contains(where: \.isWhitespace) else {
            throw Failure("OG_ENGINE_WORK must not contain whitespace or link to another work tree.")
        }
        let lock = try Files.openLock(work.appendingPathExtension("lock"), "Could not lock \(work.path).")
        defer { try? lock.close() }
        try work.makeDirectory()
        let resolved = work.resolvingSymlinksInPath()
        guard !resolved.path.contains(where: \.isWhitespace) else { throw Failure("Whitespace in \(resolved.path).") }
        var builder = Self(component: component, target: target, pin: pin, work: resolved, manifest: manifest,
                           downloads: locations.downloads, build: build)
        if component == .mtld3d { _ = try builder.checkLicense() }
        try await builder.inputs()
        if component == .mtld3d { try builder.buildRenderer(perf: perf) }
        else { try builder.buildWine() }
    }

    private func inputs() async throws {
        let archive = Archive(url: pin.url, hash: pin.hash)
        let targets: [String]
        var engineFiles: [String]
        if component == .mtld3d {
            try await archive.unpack(into: source, from: downloads, requiring: ["Makefile", "windows/Cargo.toml", "unix/Cargo.toml", "LICENSE"])
            targets = ["bin/lld-link", "bin/llvm-lib"]
            engineFiles = ["bin/winebuild", "lib/wine/i386-windows/libwinecrt0.a", "lib/wine/x86_64-windows/libwinecrt0.a"]
        } else {
            let seed = Paths.path("WINE_SRC_CACHE", work.parent.appending(path: "athei-wine-\(pin.commit.prefix(12)).tar.gz"))
            try await archive.unpack(into: source, from: downloads, requiring: ["VERSION", "configure", "COPYING.LIB", "LICENSE"], seed: seed) {
                let version = try? String(contentsOf: $0.appending(path: "VERSION"), encoding: .utf8)
                return version?.trimmingCharacters(in: .newlines) == pin.version
            }
            let compilers = target.arch == .x86_64 ? ["x86_64", "i686"] : ["aarch64", "arm64ec", "i686"]
            targets = compilers.map { "bin/\($0)-w64-mingw32-clang" }
            let needs: [Component] = component == .winemac ? [.ntdll, .win32u, .winemac] : [component]
            engineFiles = needs.flatMap { $0.outputs(of: target) }.map { "lib/wine/" + $0.target }
            if usesFreetype { engineFiles.append("lib/external/libfreetype.6.dylib") }
        }
        try await Archive.mingw(for: target).unpack(into: mingw.parent, from: downloads, requiring: targets) { root in
            targets.allSatisfy { root.appending(path: $0).executable }
        }
        try await Archive.engine(target).unpack(into: engine.root, from: downloads, requiring: engineFiles, members: engineFiles.map { "wine/" + $0 })
        for file in target.files where engineFiles.contains("lib/wine/" + file.target) {
            let original = engine.libraries.appending(path: file.target)
            guard try Files.sha256(original) == file.stock else { throw Failure("Wrong stock file: \(original.path).") }
        }
    }

    func clone(_ tree: URL, patched: Bool) throws {
        try Files.stage(tree, cloning: source) { stage in
            guard patched else { return }
            let copy = stage.parent.appending(path: "input.patch")
            var applied: [String] = []
            for patch in try component.patches(in: patches) {
                print("[\(name)] applying \(patch.lastPathComponent)")
                try Files.copy(patch, to: copy)
                applied.append("  patches/\(patch.lastPathComponent) sha256 \(try Files.sha256(copy))")
                // Apple's --posix also prevents patches from adding files (cx26/037).
                try tools.run("/usr/bin/patch", ["-p1", "--quiet", "-V", "none", "-f"], in: stage, input: copy)
            }
            let actual = applied.isEmpty ? "  (none)" : applied.joined(separator: "\n")
            guard actual == manifest else { throw Failure("The patches changed while preparing the build.") }
        }
    }

    func publish(version: String, populate: (URL) throws -> Void) throws {
        try Prebuilt.locked(build.prebuilt) {
            try Files.stage(destination) { stage in
                try populate(stage)
                // Wine patches can add third-party notices to the license.
                let tree = component == .mtld3d ? source : work.appending(path: "src-patched")
                try Files.copy(tree.appending(path: "LICENSE"), to: stage.appending(path: "LICENSE"))
                try Files.write(version + "patches, in this order:\n" + manifest + "\n", to: stage.appending(path: "VERSION"))
                guard component.matches(stage, patches: patches, engine: target) else {
                    throw Failure("The staged build no longer matches the patches.")
                }
                if component == .mtld3d { try rendererChecksums(stage) }
            }
            print("[\(name)] published \(destination.path)")
            for file in outputs {
                let hash = try Files.sha256(prebuilt.appending(path: file.source))
                print("[\(name)] \(file.source) sha256 \(hash)")
            }
        }
    }
}
