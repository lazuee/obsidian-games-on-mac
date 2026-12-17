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
        case .status: print(try installer().status())
        case .verifyResources: try installer().verifyResources()
        case .perform(let action): try installer().perform(action)
        case .copyScripts:
            var sources: [URL] = []
            while let line = readLine() { sources.append(URL(filePath: line)) }
            try installer().perform(.copyScripts(sources))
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
