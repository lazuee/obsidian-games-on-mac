import Foundation

package struct SourceArchive: Encodable, Sendable {
    package let repo, commit, hash: String
    /// The first line of the tree's VERSION file, for Wine sources.
    package var version: String?
    package var url: URL { URL(string: "https://codeload.github.com/\(repo)/tar.gz/\(commit)")! }
    package var provenance: String { "sources: \(repo) \(commit) (codeload tar.gz sha256 \(hash))" }
}

package enum Component: String, CaseIterable, Sendable {
    case ntdll, win32u, winemac, advapi32, user32, d3dcompiler, ws2_32, winecoreaudio, mtld3d

    /// The components `engine` replaces, in build order.
    package static func all(for engine: EngineDescriptor) -> [Component] {
        allCases.filter { !$0.outputs(of: engine).isEmpty }
    }

    package func archive(for engine: EngineDescriptor) -> SourceArchive? {
        self == .mtld3d ? engine.rendererSource : engine.wineSource
    }

    package func outputs(of engine: EngineDescriptor) -> [EngineDescriptor.Patch] {
        engine.files.filter { $0.source.hasPrefix(rawValue + "/") }
    }

    package func patches(in folder: URL) throws -> [URL] {
        let names = (try? Files.fm.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.filter { name in
            let parts = name.split(separator: "-", maxSplits: 2)
            return parts.count == 3 && parts[0].count == 3 && parts[0].allSatisfy(\.isNumber) &&
                parts[1] == rawValue && name.hasSuffix(".patch")
        }.sorted()
        guard !files.isEmpty || self == .mtld3d else { throw Failure("No patches for \(rawValue) in \(folder.path).") }
        return files.map { folder.appending(path: $0) }
    }

    /// Lines name each patch relative to its engine's folder, as every VERSION records them.
    package func manifest(patches folder: URL) throws -> String {
        let lines = try patches(in: folder).map { "  patches/\($0.lastPathComponent) sha256 \(try Files.sha256($0))" }
        return lines.isEmpty ? "  (none)" : lines.joined(separator: "\n")
    }

    package func matches(_ directory: URL, patches: URL, engine: EngineDescriptor) -> Bool {
        staleness(directory, patches: patches, engine: engine) == nil
    }

    /// Why `directory` is not this component of `engine` as built from `patches` today, or nil when it is.
    package func staleness(_ directory: URL, patches: URL, engine: EngineDescriptor) -> String? {
        guard let archive = archive(for: engine) else { return "\(engine.id) pins no sources for \(rawValue)" }
        guard let text = try? String(contentsOf: directory.appending(path: "VERSION"), encoding: .utf8) else {
            return "no VERSION"
        }
        let parts = text.components(separatedBy: "patches, in this order:\n")
        guard parts.count == 2 else { return "VERSION lists no patches" }
        guard parts[0].split(separator: "\n").contains(Substring(archive.provenance)) else { return "built from other sources" }
        guard self == .mtld3d || parts[0].contains("for the \(engine.name) engine") else {
            return "built for another engine"
        }
        let current: String
        do { current = try manifest(patches: patches) } catch { return error.localizedDescription }
        let built = parts[1].trimmingCharacters(in: .newlines)
        return built == current ? nil : Self.difference(built: built, current: current)
    }

    /// Manifest lines read `  patches/<name> sha256 <hash>`; a renumbered patch is one removed and one added.
    private static func difference(built: String, current: String) -> String {
        func entries(_ manifest: String) -> [(String, String)] {
            manifest.split(separator: "\n").compactMap { line in
                let fields = line.split(separator: " ")
                return fields.count == 3 ? (String(fields[0]), String(fields[2])) : nil
            }
        }
        let was = entries(built), now = entries(current)
        let wasHash = Dictionary(was, uniquingKeysWith: { first, _ in first })
        let nowHash = Dictionary(now, uniquingKeysWith: { first, _ in first })
        var changes = now.compactMap { name, hash in
            wasHash[name] == nil ? "\(name) added" : wasHash[name] != hash ? "\(name) changed" : nil
        }
        changes += was.filter { nowHash[$0.0] == nil }.map { "\($0.0) removed" }
        return changes.isEmpty ? "patches applied in another order" : changes.joined(separator: ", ")
    }
}

/// `prebuilt/` and `patches/` hold one folder per engine, named by its `folder`.
package enum Prebuilt {
    package static func locked<T>(_ root: URL, _ body: () throws -> T) throws -> T {
        let lock = URL(filePath: root.path + ".lock")
        return try Files.locked(lock, "A component build is publishing prebuilt files.") {
            for engine in EngineCatalog.known {
                for component in Component.allCases {
                    try Files.recover(root.appending(path: engine.folder).appending(path: component.rawValue))
                }
            }
            return try body()
        }
    }

    package static func verify(_ root: URL, patches: URL, engines: [EngineDescriptor] = EngineCatalog.known) throws {
        for engine in engines {
            let prebuilt = root.appending(path: engine.folder), folder = patches.appending(path: engine.folder)
            try engine.verifyPrebuilt(at: prebuilt)
            guard !engine.patched || folder.isDirectory else { throw Failure("Missing patches at \(folder.path).") }
            for component in Component.all(for: engine) {
                if let reason = component.staleness(prebuilt.appending(path: component.rawValue), patches: folder, engine: engine) {
                    throw Failure("\(engine.folder)/\(component.rawValue) is out of date (\(reason)); run swift run ogbuild component \(engine.folder) \(component.rawValue).")
                }
            }
        }
    }
}
