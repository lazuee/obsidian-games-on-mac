import AppKit
import ObsidianCore

extension CLI {
    /// Opening "run" normally starts the launcher. Its named link instead
    /// receives Wine's original argv and, for a child, its server socket.
    @MainActor static func handoff(_ entry: URL) throws -> Never {
        let bundle = Bundle.main
        let loader = try WineHandoff.loader(for: entry, in: Paths.locations, bundle: bundle,
                                            prefix: Paths.value("WINEPREFIX"))
        guard let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
              setenv("WINE_MAC_APP_BUNDLE", bundle.bundlePath, 1) == 0,
              setenv("WINEPRELOADERAPPNAME", name, 1) == 0 else { throw Failure("Cannot name the Wine app.") }

        // Register this bundle before exec. Resolving the link here would
        // make LaunchServices replace that identity with wine.app's.
        _ = NSApplication.shared
        guard let path = strdup(loader.path) else { throw Failure("Cannot prepare the Wine loader.") }
        let argv = CommandLine.unsafeArgv
        argv[0] = path
        execv(path, argv)
        throw Failure("Could not launch Wine: \(String(cString: strerror(errno)))")
    }
}
