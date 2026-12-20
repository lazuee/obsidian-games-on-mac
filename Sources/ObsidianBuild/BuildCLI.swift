import Foundation
import ObsidianCore

@main
enum BuildCLI {
    private static let usage = """
        swift run ogbuild app [--install]
        swift run ogbuild archive <new-directory>
        swift run ogbuild component <engine> <\(Component.allCases.map(\.rawValue).joined(separator: "|"))> [--perf]
        swift run ogbuild stale | verify | describe [engine]
        swift run ogbuild info <app|version|sdk|plist>
        swift run ogbuild info <archives|cache-key|wine-url|mingw-url> <engine>
        swift run ogbuild extract <engine> <new-directory> [--offline]
        swift run ogbuild extract --mingw <engine> <new-directory> [--offline]
        engines: \(EngineCatalog.known.map { "\($0.folder) (\($0.id))" }.joined(separator: ", "))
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
            // `cx26 ntdll` or, as CI names a job, `cx26/ntdll`.
            let words = args.first?.contains("/") == true ? args[0].split(separator: "/").map(String.init) + args.dropFirst() : args
            guard words.count >= 2, let engine = EngineCatalog.find(words[0]), let component = Component(rawValue: words[1]),
                  words.count == 2 || words.dropFirst(2) == ["--perf"] else { throw Failure(usage) }
            try await ComponentBuilder.build(component, of: engine, perf: words.count == 3, in: locations, from: build)
        case "stale":
            for target in WineBuild.stale(in: build) { print(target.name) }
        case "verify":
            try Prebuilt.verify(build.prebuilt, patches: build.patches)
        case "extract":
            let mingw = args.first == "--mingw"
            let words = mingw ? Array(args.dropFirst()) : args
            guard let engine = words.first.flatMap(EngineCatalog.find) else { throw Failure(usage) }
            let options = words.dropFirst()
            guard let path = options.first, !path.hasPrefix("--"),
                  options.count == 1 || options.dropFirst() == ["--offline"] else { throw Failure(usage) }
            let target = URL(filePath: path)
            guard !target.exists, !target.isLink else { throw Failure("Choose a new directory for extraction.") }
            let archive = mingw ? Archive.mingw(for: engine) : Archive.engine(engine)
            let file = try await archive.fetch(into: locations.downloads, offline: options.count == 2)
            guard !mingw else {
                try Files.publishNewDirectory(target) { try Archive.expand(file, into: $0) }
                return
            }
            try Prebuilt.locked(build.prebuilt) {
                try Prebuilt.verify(build.prebuilt, patches: build.patches, engines: [engine])
                try Files.publishNewDirectory(target) { stage in
                    try Engine(engine, root: stage, prebuilt: build.prebuilt(for: engine)).unpack(file)
                }
            }
        case "cache":
            guard (2...3).contains(args.count), let url = URL(string: args[0]) else { throw Failure(usage) }
            let archive = Archive(url: url, hash: args[1])
            let seed = args.count == 3 ? URL(filePath: args[2]) : nil
            print(try await archive.fetch(into: locations.downloads, seed: seed, offline: seed != nil).path)
        case "info":
            let engine = args.count == 2 ? EngineCatalog.find(args[1]) : nil
            switch (args.first, engine) {
            case ("app", nil): print(AppBuilder.app(in: locations.build).path)
            case ("version", nil): print(build.version)
            case ("sdk", nil): print(ComponentBuilder.sdk)
            case ("plist", nil): FileHandle.standardOutput.write(try AppBuilder.plist(for: build))
            case ("mingw-url", let engine?): print(Archive.mingw(for: engine).url)
            case ("wine-url", let engine?):
                guard let source = engine.wineSource else { throw Failure("\(engine.folder) pins no Wine sources yet.") }
                print(source.url)
            case ("archives", let engine?): print(Archive.wineInputs(for: engine).joined(separator: " "))
            case ("cache-key", let engine?): print(Archive.cacheKey(for: engine))
            default: throw Failure(usage)
            }
        case "describe":
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard args.count <= 1 else { throw Failure(usage) }
            if let name = args.first {
                guard let engine = EngineCatalog.find(name) else { throw Failure(usage) }
                print(String(decoding: try encoder.encode(engine), as: UTF8.self))
            } else {
                print(String(decoding: try encoder.encode(EngineCatalog.known), as: UTF8.self))
            }
        case "help", "-h", "--help", nil: print(usage)
        default: throw Failure(usage)
        }
    }
}
