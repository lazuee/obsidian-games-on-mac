import Foundation
import ObsidianCore

@main
enum CLI {
    static func main() {
        do { try run() }
        catch {
            print("@error \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func run() throws {
        let name = URL(filePath: CommandLine.arguments[0]).lastPathComponent
        var args = Array(CommandLine.arguments.dropFirst())
        // The generated app executables are copies of the same signed helper.
        // Patch 027 supplies exactly two arguments and only OG_GAME_DIR.
        if name == "bottle" {
            if args.first == "--cli" { args.removeFirst() }
            else if args.count == 2 { args.insert("mtld3d", at: 0) }
            else { return }
        }
        let command: String
        if name == "run" { command = "launch" }
        else { command = args.isEmpty ? "status" : args.removeFirst() }
        func argument() throws -> String {
            guard let value = args.first, !value.isEmpty else { throw Failure("Missing argument for \(command).") }
            return value
        }
        switch command {
        case "mtld3d":
            guard args.count == 2 else { throw Failure("Expected MAX_FPS and GAME_HDR.") }
            exit(try Settings.render(fps: args[0], hdr: args[1]).rawValue)
        case "find-download":
            if let path = Setup.findDownload() { print(path.path) }
            return
        case "check-zip":
            do { try Setup.checkSize(URL(filePath: argument())) }
            catch { print(error.localizedDescription) }
            return
        case "list-zip":
            print(try Setup.listing(URL(filePath: argument())), terminator: "")
            return
        default: break
        }

        let installer = try Installer(send: event)
        switch command {
        case "verify-resources": try installer.verifyResources()
        case "status": print(installer.status())
        case "launcher-path": print(try installer.launcherPath().path)
        case "game-version": print(installer.gameVersion ?? "")
        case "launch": try installer.launch()
        case "engine": try installer.perform(.engine)
        case "game": try installer.perform(.game(URL(filePath: argument()).standardizedFileURL))
        case "patches": try installer.perform(.patches)
        case "configure": try installer.perform(.configure)
        case "collect-logs": try installer.perform(.collectLogs)
        case "uninstall": try installer.perform(.uninstall)
        case "clear-shaders": try installer.perform(.clearShaders)
        case "set-retina-scale": try installer.perform(.retina(args.first ?? "1.5"))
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
