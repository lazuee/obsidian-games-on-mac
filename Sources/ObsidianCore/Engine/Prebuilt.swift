import Foundation

/// A GitHub commit that components are built from.
package struct SourceArchive: Sendable {
    package let repo, commit, hash: String
    package var url: URL { URL(string: "https://codeload.github.com/\(repo)/tar.gz/\(commit)")! }
    package var provenance: String { "sources: \(repo) \(commit) (codeload tar.gz sha256 \(hash))" }
}

package enum Component: String, CaseIterable, Sendable {
    case ntdll, win32u, winemac, advapi32, user32, shell32, d3dcompiler, ws2_32, winecoreaudio, mtld3d

    package var archive: SourceArchive { self == .mtld3d ? .renderer : .wine }
    package var outputs: [EngineDescriptor.Patch] {
        EngineDescriptor.current.files.filter { $0.source.hasPrefix(rawValue + "/") }
    }

    package func patches(in folder: URL) throws -> [URL] {
        let names = (try? Files.fm.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.filter { name in
            let parts = name.split(separator: "-", maxSplits: 2)
            return parts.count == 3 && parts[0].count == 3 && parts[0].allSatisfy(\.isNumber) &&
                parts[1] == rawValue && name.hasSuffix(".patch")
        }.sorted()
        guard !files.isEmpty || self == .mtld3d else { throw Failure("No patches for \(rawValue).") }
        return files.map { folder.appending(path: $0) }
    }

    package func manifest(patches folder: URL) throws -> String {
        Self.manifest(try patches(in: folder).map { ($0.lastPathComponent, try Files.sha256($0)) })
    }

    package static func manifest(_ patches: [(name: String, hash: String)]) -> String {
        patches.isEmpty ? "  (none)" : patches.map { "  patches/\($0.name) sha256 \($0.hash)" }.joined(separator: "\n")
    }

    /// Comes before the manifest in a component's VERSION file.
    package static let manifestTitle = "patches, in this order:\n"

    package func matches(_ directory: URL, patches: URL) -> Bool { staleness(directory, patches: patches) == nil }

    /// Why `directory` is not this component as built from `patches` today, or nil when it is.
    package func staleness(_ directory: URL, patches: URL) -> String? {
        guard let text = directory.appending(path: "VERSION").text else { return "no VERSION" }
        let parts = text.components(separatedBy: Self.manifestTitle)
        guard parts.count == 2 else { return "VERSION lists no patches" }
        guard parts[0].split(separator: "\n").contains(Substring(archive.provenance)) else { return "built from other sources" }
        guard self == .mtld3d || parts[0].contains("for the \(EngineDescriptor.current.name) engine") else {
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

package enum Prebuilt {
    package static func locked<T>(_ root: URL, _ body: () throws -> T) throws -> T {
        try Files.locked(root, "A component build is publishing prebuilt files.") {
            for component in Component.allCases {
                try Files.recover(root.appending(path: component.rawValue))
            }
            return try body()
        }
    }

    /// Runs `body` with a checkout's prebuilt files checked, and keeps component builds from replacing them.
    package static func verified<T>(_ build: Build, _ body: () throws -> T) throws -> T {
        try locked(build.prebuilt) {
            try verify(build.prebuilt, patches: build.patches)
            return try body()
        }
    }

    package static func verify(_ root: URL, patches: URL) throws {
        try EngineDescriptor.current.verifyPrebuilt(at: root)
        guard patches.isDirectory else { throw Failure("Missing patches at \(patches.path).") }
        for component in Component.allCases {
            if let reason = component.staleness(root.appending(path: component.rawValue), patches: patches) {
                throw Failure("\(component.rawValue) is out of date (\(reason)); run swift run ogbuild component \(component.rawValue).")
            }
        }
    }
}
