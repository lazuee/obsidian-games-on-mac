import Foundation
import ObsidianCore

@main
enum BuildCLI {
    private static let usage = """
        swift run ogbuild app [--install]
        swift run ogbuild archive <new-directory>
        swift run ogbuild component <\(Component.allCases.map(\.rawValue).joined(separator: "|"))> [--perf]
        swift run ogbuild stale | verify | describe
        swift run ogbuild info <app|version|sdk|archives|cache-key|plist|wine-url|mingw-url>
        swift run ogbuild extract [--mingw] <new-directory> [--offline]
        swift run ogbuild cache <https-url> <sha256> [local-archive]
        swift run ogbuild ci <ready|archive|appcast|matrix|inputs|stage|merge> [component]
        """

    static func main() async {
        do { try await run(Array(CommandLine.arguments.dropFirst())) }
        catch {
            FileHandle.standardError.write(Data("ogbuild: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func run(_ arguments: [String]) async throws {
        let args = Array(arguments.dropFirst())
        let locations = Paths.locations, build = Paths.build
        switch arguments.first {
        case "app":
            guard args.isEmpty || args == ["--install"] else { throw Failure(usage) }
            try AppBuilder(output: locations.build, from: build).build(install: !args.isEmpty)
        case "archive":
            guard args.count == 1 else { throw Failure(usage) }
            let zip = try ReleaseArchive.create(from: AppBuilder.app(in: locations.build), in: URL(filePath: args[0]))
            print(zip.path)
        case "ci":
            try Workflow.run(args, in: locations, from: build)
        case "component":
            guard let name = args.first, let component = Component(rawValue: name),
                  args.count == 1 || args == [name, "--perf"] else { throw Failure(usage) }
            try await ComponentBuilder.build(component, perf: args.count == 2, in: locations, from: build)
        case "stale":
            for component in WineBuild.stale(in: build) { print(component.rawValue) }
        case "verify":
            try Prebuilt.verify(build.prebuilt, patches: build.patches)
        case "extract":
            let mingw = args.first == "--mingw"
            let options = args.dropFirst(mingw ? 1 : 0)
            guard let path = options.first, !path.hasPrefix("--"),
                  options.count == 1 || options.dropFirst() == ["--offline"] else { throw Failure(usage) }
            let target = URL(filePath: path)
            guard !target.exists, !target.isLink else { throw Failure("Choose a new directory for extraction.") }
            let archive = mingw ? Archive.mingw : Archive.engine
            let file = try await archive.fetch(into: locations.downloads, offline: options.count == 2)
            if mingw {
                try Files.publishNewDirectory(target) { try Archive.expand(file, into: $0) }
                return
            }
            try Prebuilt.locked(build.prebuilt) {
                try Prebuilt.verify(build.prebuilt, patches: build.patches)
                try Files.publishNewDirectory(target) { stage in
                    try Engine(.current, root: stage, prebuilt: build.prebuilt).unpack(file)
                }
            }
        case "cache":
            guard (2...3).contains(args.count), let url = URL(string: args[0]) else { throw Failure(usage) }
            let archive = Archive(url: url, hash: args[1])
            let seed = args.count == 3 ? URL(filePath: args[2]) : nil
            print(try await archive.fetch(into: locations.downloads, seed: seed, offline: seed != nil).path)
        case "info":
            switch args.first {
            case "app": print(AppBuilder.app(in: locations.build).path)
            case "version": print(build.version)
            case "sdk": print(ComponentBuilder.sdk)
            case "plist": FileHandle.standardOutput.write(try AppBuilder.plist(for: build))
            case "wine-url": print(SourceArchive.wine.url)
            case "mingw-url": print(Archive.mingw.url)
            case "archives": print(Archive.wineInputs.joined(separator: " "))
            case "cache-key": print(Archive.cacheKey)
            default: throw Failure(usage)
            }
        case "describe":
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(EngineDescriptor.current), as: UTF8.self))
        case "help", "-h", "--help", nil: print(usage)
        default: throw Failure(usage)
        }
    }
}
