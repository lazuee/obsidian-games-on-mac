import Foundation

package struct SourceArchive: Sendable {
    package let repo, commit, hash: String
    package var url: URL { URL(string: "https://codeload.github.com/\(repo)/tar.gz/\(commit)")! }
    package var provenance: String { "sources: \(repo) \(commit) (codeload tar.gz sha256 \(hash))" }

    package static let wine = Self(repo: "athei/wine", commit: "d23b39774528237cafe49f9a073286f854b779c0",
                                   hash: "7002111d61bbf28e88cc2504080747d27d074907a7e278f6c78cf6cefe09746e")
    package static let renderer = Self(repo: "athei/mtld3d", commit: "3cbdd7f7b0ec8401db5d308b37a447b8ca8fe214",
                                       hash: "d8bca5b9acf1d0e0fad042b8fd05617ead3f6ea3b0542bad707486f40c0f73b0")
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
        let lines = try patches(in: folder).map { "  patches/\($0.lastPathComponent) sha256 \(try Files.sha256($0))" }
        return lines.isEmpty ? "  (none)" : lines.joined(separator: "\n")
    }

    package func matches(_ directory: URL, patches: URL) -> Bool { staleness(directory, patches: patches) == nil }

    /// Why `directory` is not this component as built from `patches` today, or nil when it is.
    package func staleness(_ directory: URL, patches: URL) -> String? {
        guard let text = try? String(contentsOf: directory.appending(path: "VERSION"), encoding: .utf8) else {
            return "no VERSION"
        }
        let parts = text.components(separatedBy: "patches, in this order:\n")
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
        let lock = URL(filePath: root.path + ".lock")
        return try Files.locked(lock, "A component build is publishing prebuilt files.") {
            for component in Component.allCases {
                try Files.recover(root.appending(path: component.rawValue))
            }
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
