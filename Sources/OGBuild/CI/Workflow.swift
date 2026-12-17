import Foundation
import ObsidianCore

/// GitHub Actions owns scheduling, credentials and publishing. Build decisions
/// and artifacts come from the same inputs and tools as a local build.
enum Workflow {
    static func run(_ arguments: [String], in locations: Locations, from build: Build) throws {
        guard let command = arguments.first, let path = Paths.env["GITHUB_OUTPUT"], !path.isEmpty else {
            throw Failure("Expected a workflow command and GITHUB_OUTPUT.")
        }
        let values: [String: String]
        switch command {
        case "ready":
            values = try readiness(build)
        case "archive":
            let release = !(Paths.env["VERSION"] ?? "").isEmpty
            let revision = release ? nil : try required("GITHUB_SHA")
            let dir = try temporaryPath("archive")
            let zip = try ReleaseArchive.create(from: AppBuilder.app(in: locations.build), in: dir,
                                                expectedVersion: build.version, revision: revision)
            // Release jobs also need the checksum file. A snapshot artifact
            // still contains only the ZIP.
            values = ["name": zip.lastPathComponent, "upload": release ? dir.path : zip.path]
        case "appcast":
            let notes = try String(contentsOf: URL(filePath: required("NOTES_FILE")), encoding: .utf8)
            let dir = try temporaryPath("appcast")
            try dir.makeDirectory()
            let feed = try Appcast.create(zip: URL(filePath: required("ZIP")), version: required("VERSION"),
                                          notes: notes, key: required("SPARKLE_ED_PRIVATE_KEY"), in: dir, from: build)
            values = ["appcast": feed.path]
        case "matrix":
            let names = try WineBuild.selection(in: build).map(\.rawValue).sorted()
            let json = String(decoding: try JSONEncoder().encode(names), as: UTF8.self)
            values = ["components": json]
        case "inputs":
            try ComponentBuilder.checkSDK(for: component(arguments))
            var cache = ["key": Archive.cacheKey]
            for (key, hash) in zip(["wine", "mingw", "engine"], Archive.wineInputs) {
                cache[key] = locations.downloads.appending(path: hash).path
            }
            values = cache
        case "stage":
            try ComponentArtifacts.stage(component(arguments), in: temporaryPath("out"), from: build)
            return
        case "merge":
            let input = try required("COMPONENTS")
            let expected = try JSONDecoder().decode([String].self, from: Data(input.utf8))
            let changed = try ComponentArtifacts.merge(expected, from: temporaryPath("prebuilt"), into: build)
            let pathspec = try temporaryPath("prebuilt-paths")
            try Files.write(changed.map { "prebuilt/\($0.rawValue)\n" }.joined(), to: pathspec)
            values = ["changed": changed.map(\.rawValue).joined(separator: " "), "pathspec": pathspec.path]
        default:
            throw Failure("Unknown workflow command: \(command)")
        }

        let handle = try FileHandle(forWritingTo: URL(filePath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        for key in values.keys.sorted() {
            guard let value = values[key], !value.contains(where: \.isNewline) else {
                throw Failure("Invalid workflow output: \(key).")
            }
            print("\(key)=\(value)")
            try handle.write(contentsOf: Data("\(key)=\(value)\n".utf8))
        }
    }

    private static func readiness(_ build: Build) throws -> [String: String] {
        var version = Paths.env["VERSION"] ?? ""
        if !version.isEmpty {
            if version.hasPrefix("v") { version.removeFirst() }
            guard ReleaseArchive.validVersion(version) else {
                throw Failure("Expected a version tag like v1.2.3.")
            }
        }
        let stale = WineBuild.stale(in: build)
        if !stale.isEmpty {
            let message = "Rebuild prebuilt files for: " + stale.map(\.rawValue).joined(separator: " ")
            if !version.isEmpty || Paths.env["GITHUB_EVENT_NAME"] == "workflow_run" { throw Failure(message) }
            print("::notice::\(message). Waiting for Build patches.")
        }
        return ["ready": String(stale.isEmpty), "version": version]
    }

    private static func component(_ args: [String]) throws -> Component {
        guard args.count == 2, let component = Component(rawValue: args[1]), component != .mtld3d else {
            throw Failure("Expected a Wine component.")
        }
        return component
    }

    static func required(_ name: String) throws -> String {
        guard let value = Paths.value(name) else { throw Failure("Missing \(name).") }
        return value
    }

    private static func temporaryPath(_ name: String) throws -> URL {
        let root = URL(filePath: try required("RUNNER_TEMP"))
        guard root.isDirectory, root.path != "/" else { throw Failure("Invalid runner temporary directory.") }
        return root.appending(path: name)
    }
}
