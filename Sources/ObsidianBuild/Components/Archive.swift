import CryptoKit
import Foundation
import ObsidianCore

struct Archive: Sendable {
    let url: URL
    let hash: String

    /// The llvm-mingw `engine`'s components are built with: CrossOver's the release
    /// they were first built with, mach9's the one its build pins (pins/redist.env).
    static func mingw(for engine: EngineDescriptor) -> Self {
        let (release, hash) = engine.arch == .x86_64
            ? ("20261006", "a7a19b11048e89372637d26279cdb7c430ed3cf8c1e224310421312bf986ebf6")
            : ("20261104", "66cbd5178c4a71b0d473e68ede172f8eb7d15d023e67f39201d0a69e21f6bf3c")
        let name = "llvm-mingw-\(release)-ucrt-macos-universal.tar.xz"
        return Self(url: URL(string: "https://github.com/mstorsjo/llvm-mingw/releases/download/\(release)/\(name)")!, hash: hash)
    }
    static func engine(_ engine: EngineDescriptor) -> Self { Self(url: engine.url, hash: engine.sha256) }

    /// What a component build of `engine` downloads: its Wine sources, llvm-mingw and the engine.
    static func wineInputs(for engine: EngineDescriptor) -> [String] {
        [engine.wineSource?.hash ?? "", mingw(for: engine).hash, engine.sha256]
    }

    static func cacheKey(for engine: EngineDescriptor) -> String {
        let data = Data((wineInputs(for: engine).joined(separator: "\n") + "\n").utf8)
        return "og-downloads-" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func cached(in downloads: URL) -> URL { downloads.appending(path: hash).appending(path: url.lastPathComponent) }

    func fetch(into downloads: URL, seed: URL? = nil, offline: Bool = false) async throws -> URL {
        let cached = cached(in: downloads)
        guard hash.wholeMatch(of: /[a-f0-9]{64}/) != nil, url.scheme == "https",
              !["", ".", "..", "/"].contains(url.lastPathComponent),
              !url.lastPathComponent.contains("/") else { throw Failure("Invalid archive URL or SHA-256.") }
        if cached.regularFile, try Files.sha256(cached) == hash { return cached }
        let file: URL
        if let seed, seed.regularFile, offline || (try? Files.sha256(seed)) == hash {
            file = seed
        } else {
            guard !offline else { throw Failure("Missing or damaged \(cached.path).") }
            FileHandle.standardError.write(Data("Downloading \(url)\n".utf8))
            let (download, response) = try await URLSession.shared.download(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                try? Files.removeFile(download)
                throw Failure("Could not download \(url).")
            }
            file = download
        }
        defer { if file != seed { try? Files.removeFile(file) } }
        // Concurrent builders may use the same cache. Hash the exact bytes
        // being published, then rename the verified copy on the same volume.
        try Files.publishFile(cached, mode: 0o600) { tmp in
            try Files.fm.copyItem(at: file, to: tmp)
            guard try Files.sha256(tmp) == hash else { throw Failure("Checksum mismatch for \(url).") }
        }
        return cached
    }

    static func expand(_ file: URL, into directory: URL, members: [String] = []) throws {
        try Tools().run("/usr/bin/tar", ["-xf", file.path, "-C", directory.path, "--strip-components", "1"] + members)
    }

    func unpack(into dest: URL, from downloads: URL, requiring files: [String], members: [String] = [],
                seed: URL? = nil, validate: (URL) -> Bool = { _ in true }) async throws {
        let stamp = ".archive-sha256"
        func complete(_ root: URL) -> Bool {
            files.allSatisfy { root.appending(path: $0).size > 0 } && validate(root)
        }
        let existing = try? String(contentsOf: dest.appending(path: stamp), encoding: .utf8)
        if existing == hash + "\n", complete(dest) { return }
        let archive = try await fetch(into: downloads, seed: seed)
        print("Unpacking \(dest.lastPathComponent)")
        try Files.stage(dest) { stage in
            try Self.expand(archive, into: stage, members: members)
            guard complete(stage) else { throw Failure("Unexpected archive layout in \(archive.path).") }
            try Files.write(hash + "\n", to: stage.appending(path: stamp))
        }
    }
}
