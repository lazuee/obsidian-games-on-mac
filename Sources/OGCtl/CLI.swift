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

    private static func run() throws {
        let argv = CommandLine.arguments
        let role = HelperRole(executable: URL(filePath: argv[0]))
        lazy var locations = Locations(environment: Paths.env, home: Paths.userHome, userCache: Paths.userCache)
        func installer() throws -> Installer { try Installer(locations, Paths.build, send: event) }

        switch try role.invocation(arguments: Array(argv.dropFirst())) {
        case .ignore: return
        case .render(let fps, let hdr): exit(try Settings.render(fps: fps, hdr: hdr, in: locations).rawValue)
        case .launch: try installer().launch()
        case .command(let command, let args): try execute(command, args, with: installer())
        }
    }

    private static func execute(_ command: String, _ args: [String], with installer: Installer) throws {
        func argument() throws -> String {
            guard let value = args.first, !value.isEmpty else { throw Failure("Missing argument for \(command).") }
            return value
        }
        switch command {
        case "verify-resources": try installer.verifyResources()
        case "status": print(installer.status())
        case "engine": try installer.perform(.engine)
        case "game": try installer.perform(.game(URL(filePath: argument()).standardizedFileURL))
        case "patches": try installer.perform(.patches)
        case "configure": try installer.perform(.configure)
        case "collect-logs": try installer.perform(.collectLogs)
        case "uninstall": try installer.perform(.uninstall)
        case "clear-shaders": try installer.perform(.clearShaders)
        case "copy-scripts":
            var sources: [URL] = []
            while let line = readLine() { sources.append(URL(filePath: line)) }
            try installer.perform(.copyScripts(sources))
        default: throw Failure("Unknown command: \(command)")
        }
    }

    private static func event(_ event: InstallEvent) {
        switch event {
        case .phase(let text): print("@phase \(text)")
        case .step(let text): print("@step \(text)")
        case .warning(let text): print("@warn \(text)")
        case .download(let bytes, let total): print("@progress Wine engine \(bytes) \(total)")
        case .done(let text): print(text.isEmpty ? "@done" : "@done \(text)")
        }
        fflush(nil)
    }
}
