import Foundation
import ObsidianCore

enum WineBuild {
    // The renderer has a separate toolchain and requires license consent.
    static let components = Component.allCases.filter { $0 != .mtld3d }

    static func stale(in build: Build) -> [Component] {
        components.filter {
            (try? $0.matches(build.prebuilt.appending(path: $0.rawValue), patches: build.patches)) != true
        }
    }

    static func selection(in build: Build) throws -> Set<Component> {
        let requested = (Paths.env["INPUT"] ?? "").split(whereSeparator: \.isWhitespace)
        if requested.contains("all") { return Set(components) }
        var picked = Set(stale(in: build))
        for name in requested {
            guard let component = Component(rawValue: String(name)), components.contains(component) else {
                throw Failure("Not a Wine component: \(name).")
            }
            picked.insert(component)
        }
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
        for path in diff.split(separator: "\0") {
            if path.hasPrefix("Sources/OGBuild/CI/") || path == "Sources/OGBuild/Components/RendererBuilder.swift" { continue }
            // Packaging assembles the app bundle; Wine components never use it.
            if path.hasPrefix("Sources/OGBuild/Packaging/") { continue }
            if path == "Package.swift" || path.hasPrefix("Sources/OGBuild/") ||
                path == "Sources/ObsidianCore/Environment/Paths.swift" ||
                // WineToolchain builds for BundleInfo's deployment target.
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
