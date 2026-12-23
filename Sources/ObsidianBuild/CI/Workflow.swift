import Foundation
import ObsidianCore

/// GitHub Actions owns scheduling, credentials and publishing. Build decisions
/// and artifacts come from the same inputs and tools as a local build.
enum Workflow {
    static func run(_ arguments: [String], in locations: Locations, from build: Build) throws {
        guard let command = arguments.first, let path = Paths.value("GITHUB_OUTPUT") else {
            throw Failure("Expected a workflow command and GITHUB_OUTPUT.")
        }
        let values: [String: String]
        switch command {
        case "ready":
            values = try readiness(build)
        case "archive":
            let release = Paths.value("VERSION") != nil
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

        let lines = try outputLines(values)
        let handle = try FileHandle(forWritingTo: URL(filePath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        for line in lines {
            print(line)
            try handle.write(contentsOf: Data("\(line)\n".utf8))
        }
    }

    /// GITHUB_OUTPUT's key=value lines, sorted. A newline would start another key.
    static func outputLines(_ values: [String: String]) throws -> [String] {
        try values.keys.sorted().map { key in
            guard let value = values[key], !value.contains(where: \.isNewline) else {
                throw Failure("Invalid workflow output: \(key).")
            }
            return "\(key)=\(value)"
        }
    }

    /// The version a tag such as v1.2.3 releases, or "" for no tag.
    static func version(fromTag tag: String) throws -> String {
        guard !tag.isEmpty else { return "" }
        var version = tag
        if version.hasPrefix("v") { version.removeFirst() }
        guard ReleaseArchive.validVersion(version) else {
            throw Failure("Expected a version tag like v1.2.3.")
        }
        return version
    }

    private static func readiness(_ build: Build) throws -> [String: String] {
        let version = try version(fromTag: Paths.value("VERSION") ?? "")
        let stale = WineBuild.stale(in: build)
        if !stale.isEmpty {
            let message = "Rebuild prebuilt files for: " + stale.map(\.rawValue).joined(separator: " ")
            if !version.isEmpty || Paths.value("GITHUB_EVENT_NAME") == "workflow_run" { throw Failure(message) }
            print("::notice::\(message). Waiting for Build patches.")
        }
        return ["ready": String(stale.isEmpty), "version": version]
    }

    private static func component(_ args: [String]) throws -> Component {
        guard args.count == 2, let component = Component(rawValue: args[1]), WineBuild.components.contains(component) else {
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
