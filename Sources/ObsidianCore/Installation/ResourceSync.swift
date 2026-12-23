import Foundation

enum ResourceSync {
    // The old patch 028 updater invokes the new app's build.sh and mirrors these files before
    // relaunching. Manual Sync should leave the same bottle as the updater.
    static let folders = ["prebuilt", "scripts"]

    /// A checkout's files change under it, and the bottle's own helper runs
    /// from the resources it would mirror into: neither has a copy to keep.
    private static func mirrors(into locations: Locations, from build: Build) -> Bool {
        !build.checkout && build.source.path != locations.resources.path
    }

    private static func files(in directory: URL) throws -> [String] {
        guard directory.isDirectory else { return [] }
        return try Files.fm.subpathsOfDirectory(atPath: directory.path).filter {
            let file = directory.appending(path: $0)
            return !file.isDirectory && file.lastPathComponent != ".DS_Store"
        }.sorted()
    }

    /// The mirrored files Sync would change, by path; a folder's name when the
    /// app has none of it to mirror.
    static func drift(in locations: Locations, from build: Build) -> [String] {
        guard mirrors(into: locations, from: build) else { return [] }
        var changed: [String] = []
        for name in folders {
            let source = build.source.appending(path: name)
            let target = locations.resources.appending(path: name)
            guard let want = try? files(in: source), !want.isEmpty, let have = try? files(in: target) else {
                changed.append(name)
                continue
            }
            changed += Set(have).subtracting(want).sorted().map { "\(name)/\($0)" }
            for file in want {
                let src = source.appending(path: file)
                if !Files.matches(src, target.appending(path: file), mode: src.permissions ?? 0o644) {
                    changed.append("\(name)/\(file)")
                }
            }
        }
        return changed
    }

    /// Replaces each mirrored folder with the app's, after which `drift` is empty.
    static func apply(in locations: Locations, from build: Build) throws {
        guard mirrors(into: locations, from: build) else { return }
        for name in folders {
            let source = build.source.appending(path: name)
            let target = locations.resources.appending(path: name)
            let names = try files(in: source)
            guard !names.isEmpty else { throw Failure("Missing app resources: \(source.path)") }
            try Files.stage(target) { stage in
                try locations.checkReplacement(of: target)
                for file in names {
                    let src = source.appending(path: file)
                    try Files.copy(src, to: stage.appending(path: file), mode: src.permissions ?? 0o644)
                }
            }
        }
    }

    static func copyScripts(_ files: [URL], in locations: Locations) throws {
        let dir = locations.resources.appending(path: "scripts")
        guard !files.isEmpty else { return }
        try Files.stage(dir, cloning: dir) { stage in
            for file in files {
                try Files.copy(file, to: stage.appending(path: file.lastPathComponent), mode: file.permissions ?? 0o644)
            }
        }
    }
}
