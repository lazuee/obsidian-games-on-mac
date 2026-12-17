import Foundation

package enum HelperInvocation: Equatable, Sendable {
    case command(String, arguments: [String])
    case launch
    case render(fps: String, hdr: String)
    case ignore
}

/// Copies of the signed CLI take their role from the executable name.
package enum HelperRole: String, Sendable {
    case cli = "ogctl"
    case bottle
    case shortcut = "run"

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
        switch command {
        case "launch": return .launch
        case "mtld3d":
            guard let render = Self.renderer(args) else { throw Failure("Expected MAX_FPS and GAME_HDR.") }
            return render
        default: return .command(command, arguments: args)
        }
    }

    private static func renderer(_ args: [String]) -> HelperInvocation? {
        guard args.count == 2 else { return nil }
        return .render(fps: args[0], hdr: args[1])
    }
}
