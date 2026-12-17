import Foundation
import ObsidianCore

enum ComponentArtifacts {
    static func stage(_ component: Component, in folder: URL, from build: Build) throws {
        try Prebuilt.locked(build.prebuilt) {
            try Files.publishNewDirectory(folder) { stage in
                try copy(component, from: build.prebuilt, to: stage, patches: build.patches)
            }
        }
    }

    static func merge(_ names: [String], from folder: URL, into build: Build) throws -> [Component] {
        let workspace = URL(filePath: try Workflow.required("GITHUB_WORKSPACE")).resolvingSymlinksInPath()
        let root = build.prebuilt
        guard Paths.env["GITHUB_ACTIONS"] == "true", ["push", "workflow_dispatch"].contains(Paths.env["GITHUB_EVENT_NAME"] ?? ""),
              workspace.path == build.source.resolvingSymlinksInPath().path,
              root.path == build.source.appending(path: "prebuilt").path, !root.isLink,
              !folder.isLink, folder.isDirectory else {
            throw Failure("Artifact import requires a writable CI checkout.")
        }
        let selected = WineBuild.components.filter { names.contains($0.rawValue) }
        guard !selected.isEmpty, selected.count == names.count,
              Set(try Files.fm.contentsOfDirectory(atPath: folder.path)) == Set(names) else {
            throw Failure("Downloaded components do not match the build matrix.")
        }
        // Never delete a live component before checking the entire replacement.
        // Import only the expected payload, not paths supplied by a ZIP.
        return try Prebuilt.locked(build.prebuilt) {
            var changed: [Component] = []
            try Files.stage(root, cloning: root) { stage in
                for component in selected.sorted(by: { $0.rawValue < $1.rawValue }) {
                    let dest = stage.appending(path: component.rawValue)
                    let old = root.appending(path: component.rawValue)
                    guard !dest.isLink else { throw Failure("Unexpected symlink at \(old.path).") }
                    if dest.exists { try Files.fm.removeItem(at: dest) }
                    try copy(component, from: folder, to: stage, patches: build.patches)
                    let modesMatch = component.outputs.allSatisfy { root.appending(path: $0.source).permissions == $0.mode }
                    if !modesMatch || !Files.fm.contentsEqual(atPath: old.path, andPath: dest.path) {
                        changed.append(component)
                    }
                }
                try Prebuilt.verify(stage, patches: build.patches)
            }
            return changed
        }
    }

    private static func copy(_ component: Component, from source: URL, to target: URL, patches: URL) throws {
        let name = component.rawValue
        let folder = source.appending(path: name)
        guard folder.isDirectory, !folder.isLink, !folder.appending(path: "VERSION").isLink,
              try component.matches(folder, patches: patches) else {
            throw Failure("Invalid or stale component: \(name).")
        }
        // upload-artifact resets permissions. Restore them from the pinned
        // inventory, including executable bits on the Unix libraries.
        var files = component.outputs.map { ($0.source, $0.mode) }
        files += ["VERSION", "LICENSE", "COPYING.LIB"].map { ("\(name)/\($0)", 0o644) }
        for (path, mode) in files {
            let file = source.appending(path: path)
            guard !file.parent.isLink, !file.isLink, file.regularFile, file.size > 0 else {
                throw Failure("Missing or unsafe component file: \(path).")
            }
            try Files.copy(file, to: target.appending(path: path), mode: mode)
        }
    }
}
