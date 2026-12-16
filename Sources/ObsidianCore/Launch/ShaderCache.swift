import Darwin
import Foundation

/// The compiled shaders the game leaves behind. Each is only a cache: once it
/// is gone the game compiles its shaders again, with slower first frames.
package enum ShaderCache {
    /// Metal keeps its cache per main bundle, and the engine's loader embeds
    /// CrossOver's Info.plist, so the game's cache has this name. Bottles of
    /// CrossOver.app itself share it.
    static let metalBundle = "com.codeweavers.CrossOver.wineloader"

    static var entries: [(name: String, url: URL)] {
        var result = [("mtld3d", Paths.game.appending(path: "RosOrigin/x64/mtld3d_shaders.bin")),
                      ("d3dcompiler", Paths.cache.appending(path: "d3dcompiler"))]
        if let root = userCacheDirectory { result.append(("Metal", root.appending(path: metalBundle))) }
        return result
    }

    /// The folder `getconf DARWIN_USER_CACHE_DIR` prints. macOS may empty it at any time.
    static var userCacheDirectory: URL? {
        if let override = Paths.env["OG_USER_CACHE"], !override.isEmpty { return URL(filePath: override) }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        return URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self))
    }

    /// One line per cache, for the diagnostics report.
    static var summary: String {
        entries.map { name, url in
            "\(name): \(url.exists ? ByteCountFormatter.string(fromByteCount: size(of: url), countStyle: .file) : "none") (\(url.path))"
        }.joined(separator: "\n")
    }

    /// Bytes on disk (allocated size, so sparse databases count right).
    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func allocated(_ file: URL) -> Int64 {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard url.isDirectory, !url.isLink else { return allocated(url) }
        guard let walker = Files.fm.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return walker.reduce(into: Int64(0)) { total, item in
            if let file = item as? URL { total += allocated(file) }
        }
    }

    /// Only with Wine stopped: mtld3d holds its cache file open while the game runs.
    static func clear(_ report: Reporter) throws {
        try Wine.requireStopped()
        for (name, url) in entries where url.exists || url.isLink {
            report.step("Clearing the \(name) shader cache")
            try Files.fm.removeItem(at: url)
        }
    }
}
