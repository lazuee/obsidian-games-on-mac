import AppKit
import ObsidianCore

@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--check-for-updates") { forwardToUpdater() }
        ObsidianGamesApp.main()
    }

    /// A launcher started before this version asks the main app to check for updates.
    /// Hand that to the updater app instead of opening the installer.
    private static func forwardToUpdater() -> Never {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = Array(CommandLine.arguments.dropFirst())
        let opened = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: BundleInfo.updater(in: Bundle.main.bundleURL),
                                           configuration: config) { _, _ in opened.signal() }
        opened.wait()
        exit(0)
    }
}
