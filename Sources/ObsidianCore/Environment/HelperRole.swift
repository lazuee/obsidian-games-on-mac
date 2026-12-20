import Foundation

package enum HelperInvocation: Equatable, Sendable {
    case perform(Action)
    case status
    case verifyResources
    /// The scripts to copy arrive on stdin, one path per line.
    case copyScripts
    case launch
    case render(fps: String, hdr: String)
    /// Lists the engines this Mac runs.
    case engines
    /// Chooses an engine by id, or the automatic one for nil.
    case useEngine(String?)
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
        case "engine":
            switch args.first {
            case nil: return .perform(.engine)
            case "list": return .engines
            case "use":
                args.removeFirst()
                let id = try argument()
                return .useEngine(id == "auto" ? nil : id)
            default: throw Failure("Use: engine, engine list, or engine use <id|auto>.")
            }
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

    /// `all`, or the items by name: game, profile, settings, downloads, caches, logs.
    private static func items(_ args: [String]) throws -> Set<DataItem> {
        if args == ["all"] { return Set(DataItem.allCases) }
        let names = DataItem.allCases.map(\.rawValue).joined(separator: ", ")
        guard !args.isEmpty else { throw Failure("Name what to clear: all, or any of \(names).") }
        return Set(try args.map { name in
            guard let item = DataItem(argument: name) else { throw Failure("Unknown data: \(name). Choose all, or any of \(names).") }
            return item
        })
    }

    private static func renderer(_ args: [String]) -> HelperInvocation? {
        guard args.count == 2 else { return nil }
        return .render(fps: args[0], hdr: args[1])
    }
}
