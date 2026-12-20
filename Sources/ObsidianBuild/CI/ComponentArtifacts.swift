import Foundation
import ObsidianCore

/// Artifacts mirror `prebuilt/`: `<engine folder>/<component>/…`.
enum ComponentArtifacts {
    static func stage(_ target: BuildTarget, in folder: URL, from build: Build) throws {
        try Prebuilt.locked(build.prebuilt) {
            try Files.publishNewDirectory(folder) { stage in
                try copy(target, from: build.prebuilt, to: stage, patches: build.patches)
            }
        }
    }

    static func merge(_ names: [String], from folder: URL, into build: Build) throws -> [BuildTarget] {
        let workspace = URL(filePath: try Workflow.required("GITHUB_WORKSPACE")).resolvingSymlinksInPath()
        let root = build.prebuilt
        guard Paths.env["GITHUB_ACTIONS"] == "true", ["push", "workflow_dispatch"].contains(Paths.env["GITHUB_EVENT_NAME"] ?? ""),
              workspace.path == build.source.resolvingSymlinksInPath().path,
              root.path == build.source.appending(path: "prebuilt").path, !root.isLink,
              !folder.isLink, folder.isDirectory else {
            throw Failure("Artifact import requires a writable CI checkout.")
        }
        let selected = WineBuild.targets.filter { names.contains($0.name) }
        let engines = Set(selected.map(\.engine.folder))
        let downloaded = try engines.flatMap { engine in
            try Files.fm.contentsOfDirectory(atPath: folder.appending(path: engine).path).map { "\(engine)/\($0)" }
        }
        guard !selected.isEmpty, selected.count == names.count,
              Set(try Files.fm.contentsOfDirectory(atPath: folder.path)) == engines, Set(downloaded) == Set(names) else {
            throw Failure("Downloaded components do not match the build matrix.")
        }
        // Never delete a live component before checking the entire replacement.
        // Import only the expected payload, not paths supplied by a ZIP.
        return try Prebuilt.locked(build.prebuilt) {
            var changed: [BuildTarget] = []
            try Files.stage(root, cloning: root) { stage in
                for target in selected.sorted() {
                    let dest = stage.appending(path: target.name)
                    let old = root.appending(path: target.name)
                    guard !dest.isLink else { throw Failure("Unexpected symlink at \(old.path).") }
                    if dest.exists { try Files.fm.removeItem(at: dest) }
                    try copy(target, from: folder, to: stage, patches: build.patches)
                    let live = root.appending(path: target.engine.folder)
                    let modesMatch = target.component.outputs(of: target.engine).allSatisfy {
                        live.appending(path: $0.source).permissions == $0.mode
                    }
                    if !modesMatch || !Files.fm.contentsEqual(atPath: old.path, andPath: dest.path) {
                        changed.append(target)
                    }
                }
                try Prebuilt.verify(stage, patches: build.patches)
            }
            return changed
        }
    }

    /// Copies one target between two roots laid out like `prebuilt/`.
    private static func copy(_ target: BuildTarget, from source: URL, to destination: URL, patches: URL) throws {
        let engine = target.engine, name = target.component.rawValue
        let from = source.appending(path: engine.folder), to = destination.appending(path: engine.folder)
        let folder = from.appending(path: name)
        guard !from.isLink, folder.isDirectory, !folder.isLink, !folder.appending(path: "VERSION").isLink,
              target.component.matches(folder, patches: patches.appending(path: engine.folder), engine: engine) else {
            throw Failure("Invalid or stale component: \(target.name).")
        }
        // upload-artifact resets permissions. Restore them from the pinned
        // inventory, including executable bits on the Unix libraries.
        var files = target.component.outputs(of: engine).map { ($0.source, $0.mode) }
        files += ["VERSION", "LICENSE", "COPYING.LIB"].map { ("\(name)/\($0)", 0o644) }
        for (path, mode) in files {
            let file = from.appending(path: path)
            guard !file.parent.isLink, !file.isLink, file.regularFile, file.size > 0 else {
                throw Failure("Missing or unsafe component file: \(target.engine.folder)/\(path).")
            }
            try Files.copy(file, to: to.appending(path: path), mode: mode)
        }
    }
}
