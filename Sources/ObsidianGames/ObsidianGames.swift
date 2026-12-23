import AppKit
import ObsidianCore
import SwiftUI

@main
enum Entry {
    static func main() {
        if Flag.checkForUpdates.isSet(in: CommandLine.arguments) { forwardToHelper() }
        ObsidianGamesApp.main()
    }

    /// A launcher started before this version asks the main app to check for updates.
    /// Hand that to the helper app instead of opening the installer.
    private static func forwardToHelper() -> Never {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = Array(CommandLine.arguments.dropFirst())
        let opened = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: BundleInfo.helper(in: Bundle.main.bundleURL),
                                           configuration: config) { _, _ in opened.signal() }
        opened.wait()
        exit(0)
    }
}

struct ObsidianGamesApp: App {
    @NSApplicationDelegateAdaptor(AppMenu.self) private var appMenu
    @State private var runner = Runner()

    var body: some Scene {
        WindowGroup { ContentView(runner: runner) }
            .windowResizability(.contentSize)
    }
}

/// The menu bar, minus what this app cannot do: it is the installer or the Out of sync window, the
/// launcher's own window is Wine's. The app menu (with Quit) and Window stay.
@MainActor
final class AppMenu: NSObject, NSApplicationDelegate {
    /// What to remove from each menu, by key equivalent: "w" is Command-W, "Q" is Command-Shift-Q
    /// and "" is an item without one, such as a separator.
    private static let unused: KeyValuePairs<String, Set<String>> = [
        "File": ["n", "w", "Q"], "Edit": ["z", "x", "c", "v", "$", "a", "d", ""], "View": ["'", "b", "f"],
        "Window": ["m", "", "M"], "Help": ["?", "s"],
    ]
    /// The same for the app menu, whose title is the app's name.
    private static let unusedInAppMenu: Set<String> = ["h", "s", ""]

    /// Removes them. A tick late: SwiftUI installs its menus after this delegate is asked, and
    /// rewrites only what it knows, so the removal would not stick from applicationDidFinishLaunching.
    /// (Again a second later for the items it adds while opening.)
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.prune() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.prune() }
    }

    private func prune() {
        guard let main = NSApp.mainMenu else { return }
        for (title, keys) in Self.unused {
            guard let entry = main.item(withTitle: title), let menu = entry.submenu else { continue }
            remove(keys, from: menu)
            if menu.items.isEmpty {
                main.removeItem(entry)
            } else {
                // SwiftUI leaves the parent disabled while its own items are checked for it
                entry.isEnabled = true
                menu.autoenablesItems = false
            }
        }
        if let app = main.items.first?.submenu { remove(Self.unusedInAppMenu, from: app) }
    }

    private func remove(_ keys: Set<String>, from menu: NSMenu) {
        for item in menu.items where keys.contains(key(item)) { menu.removeItem(item) }
    }

    /// Shift makes the key upper case; Option and Control add a "!" and a "^" before it.
    private func key(_ item: NSMenuItem) -> String {
        let mask = item.keyEquivalentModifierMask
        return (mask.contains(.option) ? "!" : "") + (mask.contains(.control) ? "^" : "")
            + (mask.contains(.shift) ? item.keyEquivalent.uppercased() : item.keyEquivalent)
    }
}
