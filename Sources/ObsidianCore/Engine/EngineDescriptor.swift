import Foundation

package struct EngineDescriptor: Codable, Sendable {
    package struct Patch: Codable, Sendable {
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

    static func load() throws -> Self {
        // Only a source checkout accepts custom engine data. Never let a
        // shell or an older launcher change the pins of a distributed app.
        guard Paths.checkout, let json = Paths.env["OG_ENGINE_MANIFEST"] else { return .current }
        let descriptor = try JSONDecoder().decode(Self.self, from: Data(json.utf8))
        func relative(_ path: String) -> Bool {
            path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0")
            }
        }
        guard !descriptor.files.isEmpty, descriptor.bytes > 0, descriptor.url.scheme == "https",
              descriptor.alternate.scheme == "https", relative(descriptor.url.lastPathComponent),
              relative(descriptor.name), descriptor.legacy.keys.allSatisfy(relative),
              descriptor.files.allSatisfy({ file in
                  relative(file.source) && relative(file.target) && [0o644, 0o755].contains(file.mode)
              }) else { throw Failure("Invalid Wine engine manifest.") }
        return descriptor
    }

    package func verifyPrebuilt(at directory: URL = Paths.prebuilt) throws {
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

    // Sync can restore a live file only when its original is still available.
    // Use this same check for status, repair and the staged engine.
    var installIssue: URL? {
        let stamp = Paths.layout.stamp
        guard (try? String(contentsOf: stamp, encoding: .utf8).trimmingCharacters(in: .newlines)) == marker
        else { return stamp }
        return invalidOriginal(in: Paths.engine)
    }

    func validLoader(_ loader: URL) -> Bool {
        loader.regularFile && loader.executable && (try? Files.sha256(loader)) == loaderHash
    }

    private func invalidOriginal(in engine: URL) -> URL? {
        let layout = EngineLayout(root: engine)
        for tool in [layout.wine, layout.server] where !tool.regularFile || !tool.executable { return tool }
        guard validLoader(layout.loader) else { return layout.loader }
        let root = layout.libraries
        for file in files {
            let dest = root.appending(path: file.target)
            let backup = dest.appendingPathExtension("stock")
            // A component first patched in a newer release has no backup yet.
            let original = backup.exists ? backup : dest
            guard original.regularFile, (try? Files.sha256(original)) == file.stock else { return original }
        }
        return nil
    }

    func unpatched(_ engine: URL = Paths.engine) -> [String] {
        let root = EngineLayout(root: engine).libraries
        return files.compactMap { file in
            let dest = root.appending(path: file.target)
            let src = Paths.prebuilt.appending(path: file.source)
            guard dest.appendingPathExtension("stock").regularFile,
                  Files.matches(src, dest, mode: file.mode) else { return dest.relative(to: Paths.resources) }
            return nil
        }
    }

    func patchStagedEngine(_ engine: URL) throws {
        if let file = invalidOriginal(in: engine) {
            throw Failure("Wine does not match the expected build: \(file.relative(to: engine)). Choose Install Engine.")
        }
        let root = EngineLayout(root: engine).libraries
        for file in files {
            let dest = root.appending(path: file.target)
            let backup = dest.appendingPathExtension("stock")
            let src = Paths.prebuilt.appending(path: file.source)
            if !backup.exists { try Files.copy(dest, to: backup, mode: file.mode) }
            if !Files.matches(src, dest, mode: file.mode) { try Files.copy(src, to: dest, mode: file.mode) }
        }
        guard unpatched(engine).isEmpty else { throw Failure("The staged Wine engine did not pass verification.") }
    }
}
