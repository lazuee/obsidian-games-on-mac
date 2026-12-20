import Foundation
import ObsidianCore

enum WineBuild {
    // The renderer has a separate toolchain and requires license consent.
    static let targets = EngineCatalog.known.flatMap { engine in
        Component.all(for: engine).filter { $0 != .mtld3d }.map { BuildTarget(engine, $0) }
    }

    static func stale(in build: Build) -> [BuildTarget] {
        targets.filter {
            !$0.component.matches(build.prebuilt(for: $0.engine).appending(path: $0.component.rawValue),
                                  patches: build.patches(for: $0.engine), engine: $0.engine)
        }
    }

    static func selection(in build: Build) throws -> Set<BuildTarget> {
        var picked = try requested(Paths.env["INPUT"] ?? "")
        if picked == Set(targets) { return picked }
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

    /// The workflow input, separated by whitespace: `all`, a component of every
    /// engine that has it (`ntdll`), or one engine's (`cx26/ntdll`).
    static func requested(_ input: String) throws -> Set<BuildTarget> {
        let names = input.split(whereSeparator: \.isWhitespace).map(String.init)
        if names.contains("all") { return Set(targets) }
        return try Set(names.flatMap { name in
            let matches = targets.filter { $0.name == name || $0.component.rawValue == name }
            guard !matches.isEmpty else { throw Failure("Not a Wine component: \(name).") }
            return matches
        })
    }

    /// The targets a change to these repository paths must rebuild.
    static func affected(by paths: [String]) -> Set<BuildTarget> {
        var picked = Set<BuildTarget>()
        for path in paths {
            if path.hasPrefix("Sources/ObsidianBuild/CI/") || path == "Sources/ObsidianBuild/Components/RendererBuilder.swift" { continue }
            // Packaging assembles the app bundle; Wine components never use it.
            if path.hasPrefix("Sources/ObsidianBuild/Packaging/") { continue }
            if path == "Package.swift" || path.hasPrefix("Sources/ObsidianBuild/") ||
                path == "Sources/ObsidianCore/Environment/Paths.swift" ||
                // WineToolchain builds for BundleInfo's deployment target.
                path == "Sources/ObsidianCore/Shortcuts/BundleInfo.swift" ||
                path.hasPrefix("Sources/ObsidianCore/Engine/") || path.hasPrefix("Sources/ObsidianCore/Support/") {
                return Set(targets)
            }
            let patch = path.wholeMatch(of: /patches\/([a-z0-9]+)\/[0-9]+-([a-z0-9_]+)-.*\.patch/)
            if let patch, let target = BuildTarget("\(patch.1)/\(patch.2)"), targets.contains(target) {
                picked.insert(target)
            }
        }
        return picked
    }
}
