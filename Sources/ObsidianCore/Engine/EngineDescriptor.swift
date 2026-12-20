import Foundation

package struct EngineDescriptor: Encodable, Sendable {
    package struct Patch: Encodable, Sendable {
        package let source, target: String
        package let mode: Int
        package let stock: String
        var magic: Data { mode == 0o755 ? Data([0xcf, 0xfa, 0xed, 0xfe]) : Data([0x4d, 0x5a]) }
    }
    package enum Arch: String, Encodable, Sendable { case x86_64, arm64 }

    package let name, title, sha256, loaderHash, layout: String
    /// The app-managed mtld3d build. An engine may ship its own even when this is nil.
    package let renderer, rendererHash: String?
    package let legacyConfig: String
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

    /// The id config.conf's WINE_ENGINE names.
    package var id = "test"
    package var arch = Arch.x86_64
    package var systems = MacOSRange(from: MacOS(26, 0))
    /// Where bin/ and lib/ sit in the unpacked tree, which a signed loader
    /// bundle may wrap.
    package var tree = ""
    package var loader = "lib/wine/x86_64-unix/wine"
    /// The engine's folder in `prebuilt/` and `patches/`.
    package var folder = "test"
    /// The engine's folder in the bottle.
    package var installFolder: String?
    /// The engine's Wine prefix in the bottle. CrossOver keeps the one older
    /// releases made; each other engine has its own, since a prefix holds that
    /// engine's arch and Wine version. The game and registry are shared (SharedData).
    package var prefixFolder: String { installFolder == nil ? "prefix-\(folder)" : "prefix" }
    /// The Wine and mtld3d sources its components are built from.
    package var wineSource: SourceArchive?
    package var rendererSource: SourceArchive?
    var experimentalWarning: String?

    /// Both the installer picker and the launcher's Settings menu use this label.
    package var choiceTitle: String { experimentalWarning == nil ? title : "\(title) — Experimental" }

    package var needsRosetta: Bool { arch == .x86_64 }

    /// Only engines with the named pipe server in winemac (cx26/037).
    package var supportsDiscordRPC: Bool { folder == Self.cx26v030.folder }
    /// Whether the engine carries this project's Wine patches. Without them
    /// there are no launcher menu additions.
    package var patched: Bool { !files.isEmpty }
    /// CrossOver can run a hard link inside each app. Mach9 must run its
    /// provisioned loader in place, after the app registers with macOS.
    /// Don't add aliases if the engine tree itself is inside the signed app.
    enum AppLoader { case none, linked, handoff }

    var appLoader: AppLoader {
        guard patched, tree.isEmpty else { return .none }
        return arch == .x86_64 ? .linked : .handoff
    }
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
        guard let renderer else { return }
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

/// A macOS release by major and minor version, the granularity engines need.
package struct MacOS: Comparable, Encodable, Sendable {
    package let major, minor: Int
    package init(_ major: Int, _ minor: Int) { (self.major, self.minor) = (major, minor) }
    package init(_ version: OperatingSystemVersion) { self.init(version.majorVersion, version.minorVersion) }
    package static var current: MacOS { MacOS(ProcessInfo.processInfo.operatingSystemVersion) }
    package static func < (a: MacOS, b: MacOS) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
}

/// The macOS releases an engine runs on: from a release, up to the last
/// release of a major version, or open-ended.
package struct MacOSRange: Encodable, Sendable {
    package let from: MacOS
    package let lastMajor: Int?
    package init(from: MacOS, lastMajor: Int? = nil) { (self.from, self.lastMajor) = (from, lastMajor) }
    package func contains(_ system: MacOS) -> Bool { system >= from && lastMajor.map { system.major <= $0 } ?? true }
}
