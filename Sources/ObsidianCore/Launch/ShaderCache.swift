import Foundation

/// The compiled shaders the game leaves behind. Each is only a cache: once it
/// is gone the game compiles its shaders again, with slower first frames.
package enum ShaderCache {
    /// Metal keeps its cache per main bundle, and each engine's loader embeds
    /// its maker's Info.plist, so the game's cache has these names. Bottles of
    /// CrossOver.app and Mach9.app themselves share them.
    static let metalBundles = [("CrossOver", "com.codeweavers.CrossOver.wineloader"), ("Mach9", "app.mach9.loader")]

    static func entries(in locations: Locations) -> [(name: String, url: URL)] {
        var result = [("mtld3d", locations.game.appending(path: "RosOrigin/x64/mtld3d_shaders.bin")),
                      ("d3dcompiler", locations.cache.appending(path: "d3dcompiler"))]
        if let root = locations.userCache {
            result += metalBundles.map { ("Metal (\($0.0))", root.appending(path: $0.1)) }
        }
        return result
    }

    /// One line per cache, for the diagnostics report.
    static func summary(in locations: Locations) -> String {
        entries(in: locations).map { name, url in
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
    static func clear(in locations: Locations, wine: any Wine, report: Reporter) throws {
        try wine.requireStopped()
        for (name, url) in entries(in: locations) where url.exists || url.isLink {
            report.step("Clearing the \(name) shader cache")
            try Files.fm.removeItem(at: url)
        }
    }
}
