import Foundation

package enum HelperInvocation: Equatable, Sendable {
    case perform(Action)
    case status
    case verifyResources
    /// The scripts to copy arrive on stdin, one path per line.
    case copyScripts
    case launch
    case render(fps: String, hdr: String)
    case ignore
}

/// Copies of the signed CLI take their role from the executable name.
package enum HelperRole: String, Sendable {
    case cli = "ogctl"
    case bottle
    case shortcut = "run"

    /// The command a visible installer hands the launch to the helper with.
    package static let launchCommand = "launch"

    package init(executable: URL) {
        self = Self(rawValue: executable.lastPathComponent) ?? .cli
    }

    package func executable(in app: URL) -> URL {
        app.appending(path: "Contents/MacOS/\(rawValue)")
    }

    package func invocation(arguments: [String]) throws -> HelperInvocation {
        var args = arguments
        switch self {
        case .shortcut: return .launch
        case .bottle:
            // The bottle's build.sh passes --cli even for a one-word command.
            // Patch 027 passes just FPS and HDR. Other opens stay silent.
            guard args.first == "--cli" else { return Self.renderer(args) ?? .ignore }
            args.removeFirst()
        case .cli: break
        }

        let command = args.isEmpty ? "status" : args.removeFirst()
        func argument() throws -> String {
            guard let value = args.first, !value.isEmpty else { throw Failure("Missing argument for \(command).") }
            return value
        }
        switch command {
        case Self.launchCommand: return .launch
        case "mtld3d":
            guard let render = Self.renderer(args) else { throw Failure("Expected MAX_FPS and GAME_HDR.") }
            return render
        case "status": return .status
        case "verify-resources": return .verifyResources
        case "copy-scripts": return .copyScripts
        case "engine": return .perform(.engine)
        case "game": return .perform(.game(URL(filePath: try argument()).standardizedFileURL))
        case "patches": return .perform(.patches)
        case "configure": return .perform(.configure)
        case "collect-logs": return .perform(.collectLogs)
        case "uninstall": return .perform(.uninstall)
        case "clear-data": return .perform(.clearData(try Self.items(args)))
        case "clear-shaders": return .perform(.clearShaders)
        default: throw Failure("Unknown command: \(command)")
        }
    }

    /// `all`, or the items by name: engine, game, profile, settings, downloads, caches, logs.
    private static func items(_ args: [String]) throws -> Set<DataItem> {
        if args == ["all"] { return Set(DataItem.allCases) }
        let names = DataItem.allCases.map(\.rawValue).joined(separator: ", ")
        guard !args.isEmpty else { throw Failure("Name what to clear: all, or any of \(names).") }
        return Set(try args.map { name in
            guard let item = DataItem(rawValue: name) else { throw Failure("Unknown data: \(name). Choose all, or any of \(names).") }
            return item
        })
    }

    private static func renderer(_ args: [String]) -> HelperInvocation? {
        guard args.count == 2 else { return nil }
        return .render(fps: args[0], hdr: args[1])
    }
}

package enum HelperErrorOutput {
    private static let prefix = "@error "

    package static func encode(_ message: String) -> String { prefix + message }

    // Startup diagnostics on stderr can accompany ogctl's error on stdout.
    static func decode(_ output: String) -> String? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text.replacingOccurrences(of: prefix, with: "")
    }
}

// ogctl keeps the progress lines the shell scripts printed, for anything still parsing them.
extension InstallEvent {
    package var helperLine: String {
        switch self {
        case .phase(let text): "@phase \(text)"
        case .step(let text): "@step \(text)"
        case .warning(let text): "@warn \(text)"
        case .download(let bytes, let total): "@progress Wine engine \(bytes) \(total)"
        case .done(let text): text.isEmpty ? "@done" : "@done \(text)"
        }
    }
}
