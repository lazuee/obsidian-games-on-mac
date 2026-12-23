import Foundation

/// One engine tree, checked against one descriptor and patched from one
/// prebuilt folder. A staged tree answers the same way as the published one,
/// so status, repair and installation share these checks.
package struct Engine: Sendable {
    package let descriptor: EngineDescriptor
    package let layout: EngineLayout
    let prebuilt: URL

    package init(_ descriptor: EngineDescriptor, root: URL, prebuilt: URL) {
        self.descriptor = descriptor
        layout = EngineLayout(root: root)
        self.prebuilt = prebuilt
    }

    /// The same engine and prebuilt files at another root, such as a stage.
    func at(_ root: URL) -> Engine { Engine(descriptor, root: root, prebuilt: prebuilt) }

    package func verifyPrebuilt() throws { try descriptor.verifyPrebuilt(at: prebuilt) }

    /// The first file showing this tree is not the descriptor's engine, or
    /// nil. Sync can restore a live file only when its original is still
    /// available, so a patched file is judged by its backup.
    var issue: URL? {
        guard layout.stamp.text?.trimmingCharacters(in: .newlines) == descriptor.marker else { return layout.stamp }
        return invalidOriginal
    }

    // The stamp is written last, so a freshly unpacked tree has none yet.
    private var invalidOriginal: URL? {
        for tool in [layout.wine, layout.server] where !tool.regularFile || !tool.executable { return tool }
        guard descriptor.validLoader(layout.loader) else { return layout.loader }
        for file in descriptor.files {
            let dest = layout.live(file), backup = layout.backup(file)
            // A component first patched in a newer release has no backup yet.
            let original = backup.exists ? backup : dest
            guard original.regularFile, (try? Files.sha256(original)) == file.stock else { return original }
        }
        return nil
    }

    /// Live files that differ from their prebuilt replacement or have no backup.
    func unpatched() -> [URL] {
        descriptor.files.compactMap { file in
            let dest = layout.live(file)
            guard layout.backup(file).regularFile,
                  Files.matches(prebuilt.appending(path: file.source), dest, mode: file.mode) else { return dest }
            return nil
        }
    }

    /// Backs up each original once, then installs its replacement. Changes
    /// nothing when any original does not match the descriptor.
    func patch() throws {
        if let file = invalidOriginal {
            throw Failure("Wine does not match the expected build: \(file.relative(to: layout.root)). Choose Install Engine.")
        }
        for file in descriptor.files {
            let dest = layout.live(file), backup = layout.backup(file), src = prebuilt.appending(path: file.source)
            if !backup.exists { try Files.copy(dest, to: backup, mode: file.mode) }
            if !Files.matches(src, dest, mode: file.mode) { try Files.copy(src, to: dest, mode: file.mode) }
        }
        guard unpatched().isEmpty else { throw Failure("The staged Wine engine did not pass verification.") }
    }

    /// Unpacks the descriptor's archive into this (empty, staged) root and patches it.
    package func unpack(_ archive: URL, log: URL? = nil, beforePatch: () -> Void = {}) throws {
        try ProcessRunner.run("/usr/bin/tar", ["-xJf", archive.path, "-C", layout.root.path,
                                              "--strip-components", "1", "wine"], log: log)
        for name in ["include", "lib/wine/tests", "share/man"] {
            let dir = layout.root.appending(path: name)
            if dir.exists { try Files.fm.removeItem(at: dir) }
        }
        beforePatch()
        try patch()
    }

    func writeStamp() throws { try Files.write(descriptor.marker + "\n", to: layout.stamp) }
}

/// Archive-relative paths are the same during staging and after publication.
package struct EngineLayout: Sendable {
    package let root: URL
    package init(root: URL) { self.root = root }

    package var wine: URL { root.appending(path: "bin/wine") }
    package var server: URL { root.appending(path: "bin/wineserver") }
    package var libraries: URL { root.appending(path: "lib/wine") }
    package var loader: URL { libraries.appending(path: "x86_64-unix/wine") }
    var stamp: URL { root.appending(path: ".eng-source") }

    /// The file Wine loads, which a patch replaces.
    package func live(_ file: EngineDescriptor.Patch) -> URL { libraries.appending(path: file.target) }
    /// Its original, kept beside it.
    func backup(_ file: EngineDescriptor.Patch) -> URL { live(file).appendingPathExtension("stock") }
}

package struct EngineDescriptor: Encodable, Sendable {
    package struct Patch: Encodable, Sendable {
        package let source, target: String
        package let mode: Int
        package let stock: String
        var magic: Data { mode == 0o755 ? Data([0xcf, 0xfa, 0xed, 0xfe]) : Data([0x4d, 0x5a]) }
    }
    package let name, title, sha256, loaderHash, layout, renderer, rendererHash, legacyConfig: String
    package let url, alternate: URL

    /// The servers a download may end on after redirects: the descriptor's own
    /// hosts, and GitHub's asset CDNs. GitHub moves assets between CDN hosts
    /// without notice, so the whole githubusercontent.com domain is accepted.
    package func allowsDownload(from host: String) -> Bool {
        let host = host.lowercased()
        return [url, alternate].compactMap { $0.host?.lowercased() }.contains(host)
            || host.hasSuffix(".githubusercontent.com")
    }
    package let bytes: Int64
    package let files: [Patch]
    package let legacy: [String: [String]]

    var marker: String { "\(sha256):\(layout)" }

    package func verifyPrebuilt(at directory: URL) throws {
        for file in files {
            let url = directory.appending(path: file.source)
            guard let input = try? FileHandle(forReadingFrom: url) else { throw Failure("Missing \(url.path).") }
            defer { try? input.close() }
            guard try input.read(upToCount: file.magic.count) == file.magic else {
                throw Failure("Damaged file: \(url.path).")
            }
        }
        let root = directory.appending(path: "mtld3d")
        let manifest = root.appending(path: "SHA256SUMS")
        let error = Failure("Missing or mismatched mtld3d \(renderer) files.")
        guard try Files.sha256(manifest) == rendererHash,
              try String(contentsOf: root.appending(path: "VERSION"), encoding: .utf8).split(separator: "\n").first.map(String.init) == renderer
        else { throw error }
        for line in try String(contentsOf: manifest, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2,
                  try Files.sha256(root.appending(path: parts[1].trimmingCharacters(in: .whitespaces))) == parts[0]
            else { throw error }
        }
    }

    func validLoader(_ loader: URL) -> Bool {
        loader.regularFile && loader.executable && (try? Files.sha256(loader)) == loaderHash
    }
}
