import Foundation
import ObsidianCore

@main
enum CLI {
    static func main() {
        do { try run() }
        catch {
            print(HelperErrorOutput.encode(error.localizedDescription))
            exit(1)
        }
    }

    @MainActor private static func run() throws {
        let argv = CommandLine.arguments
        let entry = URL(filePath: argv[0])
        if entry.pathExtension == "exe" { try handoff(entry) }
        let role = HelperRole(executable: entry)
        let locations = Paths.locations
        func installer() throws -> Installer { try Installer(locations, Paths.build, send: event) }

        switch try role.invocation(arguments: Array(argv.dropFirst())) {
        case .ignore: return
        case .render(let fps, let hdr): exit(try RendererConfig.write(fps: fps, hdr: hdr, in: locations).rawValue)
        case .launch: try installer().launch(from: role == .shortcut ? .shortcut : .helper)
        case .status: print(try installer().status())
        case .engines: print(try installer().engineList)
        case .useEngine(let id): try installer().choose(engine: id)
        case .verifyResources: try installer().verifyResources()
        case .perform(.collectLogs):
            try Installer(locations, Paths.build) { event in
                Self.event(event)
                if case .done(let zip) = event { _ = try? ProcessRunner.run("/usr/bin/open", ["-R", zip]) }
            }.perform(.collectLogs)
        case .perform(let action): try installer().perform(action)
        case .copyScripts:
            var sources: [URL] = []
            while let line = readLine() { sources.append(URL(filePath: line)) }
            try installer().perform(.copyScripts(sources))
        }
    }

    private static func event(_ event: InstallEvent) {
        print(event.helperLine)
        fflush(nil)
    }
}
