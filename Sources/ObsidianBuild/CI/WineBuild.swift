import Foundation
import ObsidianCore

enum WineBuild {
    // The renderer has a separate toolchain and requires license consent.
    static let components = Component.allCases.filter { $0 != .mtld3d }

    static func stale(in build: Build) -> [Component] {
        components.filter {
            !$0.matches(build.prebuilt.appending(path: $0.rawValue), patches: build.patches)
        }
    }

    static func selection(in build: Build) throws -> Set<Component> {
        var picked = try requested(Paths.env["INPUT"] ?? "")
        if picked == Set(components) { return picked }
        picked.formUnion(stale(in: build))
        let bases = [Paths.env["PR_BASE"], Paths.env["BEFORE"]]
        guard let base = bases.compactMap({ $0 }).first(where: { !$0.isEmpty }),
              !base.allSatisfy({ $0 == "0" }) else { return picked }
        let head = try Workflow.required("GITHUB_SHA")
        guard [base, head].allSatisfy({ $0.wholeMatch(of: /[0-9a-fA-F]{40}|[0-9a-fA-F]{64}/) != nil }) else {
            throw Failure("Invalid Git revision for component selection.")
        }
        // Both Git invocations must see the same worktree and object store.
        let repo = build.source
        let tools = Tools()
        guard try ProcessRunner.run("/usr/bin/git", ["cat-file", "-e", "\(base)^{commit}"],
                                    environment: tools.environment, requireSuccess: false, directory: repo) == 0 else { return picked }
        // Treat renames as both a removal and an addition, even across components.
        let diff = try tools.output("/usr/bin/git", ["diff", "--no-renames", "--name-only", "-z", base, head, "--"], in: repo)
        return picked.union(affected(by: diff.split(separator: "\0").map(String.init)))
    }

    /// The components the workflow input names, separated by whitespace; "all" picks every one.
    static func requested(_ input: String) throws -> Set<Component> {
        let names = input.split(whereSeparator: \.isWhitespace)
        if names.contains("all") { return Set(components) }
        return try Set(names.map { name in
            guard let component = Component(rawValue: String(name)), components.contains(component) else {
                throw Failure("Not a Wine component: \(name).")
            }
            return component
        })
    }

    /// The components a change to these repository paths must rebuild.
    static func affected(by paths: [String]) -> Set<Component> {
        var picked = Set<Component>()
        for path in paths {
            if path.hasPrefix("Sources/ObsidianBuild/CI/") || path == "Sources/ObsidianBuild/Components/RendererBuilder.swift" { continue }
            // Packaging assembles the app bundle; Wine components never use it.
            if path.hasPrefix("Sources/ObsidianBuild/Packaging/") { continue }
            if path == "Package.swift" || path.hasPrefix("Sources/ObsidianBuild/") ||
                path == "Sources/ObsidianCore/Environment/Paths.swift" ||
                // WineBuilder builds for BundleInfo's deployment target.
                path == "Sources/ObsidianCore/Shortcuts/BundleInfo.swift" ||
                path.hasPrefix("Sources/ObsidianCore/Engine/") || path.hasPrefix("Sources/ObsidianCore/Support/") {
                return Set(components)
            }
            let patch = path.wholeMatch(of: /patches\/[0-9]+-([a-z0-9_]+)-.*\.patch/)
            if let name = patch?.1, let component = Component(rawValue: String(name)),
               components.contains(component) {
                picked.insert(component)
            }
        }
        return picked
    }
}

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
              component.matches(folder, patches: patches) else {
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
