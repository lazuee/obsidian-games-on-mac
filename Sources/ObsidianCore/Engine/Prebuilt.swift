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
    case ntdll, win32u, winemac, advapi32, user32, d3dcompiler, ws2_32, winecoreaudio, mtld3d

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

    package func matches(_ directory: URL, patches: URL) throws -> Bool {
        let text = try String(contentsOf: directory.appending(path: "VERSION"), encoding: .utf8)
        let parts = text.components(separatedBy: "patches, in this order:\n")
        guard parts.count == 2, parts[0].split(separator: "\n").contains(Substring(archive.provenance)),
              self == .mtld3d || parts[0].contains("for the \(EngineDescriptor.current.name) engine") else { return false }
        return try parts[1].trimmingCharacters(in: .newlines) == manifest(patches: patches)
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
            guard (try? component.matches(root.appending(path: component.rawValue), patches: patches)) == true else {
                throw Failure("\(component.rawValue) is out of date; run swift run ogbuild component \(component.rawValue).")
            }
        }
    }
}
