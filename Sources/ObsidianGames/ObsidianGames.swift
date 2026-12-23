import AppKit
import ObsidianCore
import SwiftUI

@main
enum Entry {
    static func main() {
        if Flag.checkForUpdates.isSet(in: CommandLine.arguments) { forwardToUpdater() }
        ObsidianGamesApp.main()
    }

    /// A launcher started before this version asks the main app to check for updates.
    /// Hand that to the helper app instead of opening the installer.
    private static func forwardToUpdater() -> Never {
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
    private static let appMenu = MenuItemList("h", "s", "h", "")
    private static let fileMenu = MenuItemList("n", "w", "Q")
    private static let editMenu = MenuItemList("z", "x", "c", "v", "$", "a", "d", "")
    private static let viewMenu = MenuItemList("'", "b", "f")
    private static let windowMenu = MenuItemList("m", "", "M", "")
    private static let helpMenu = MenuItemList("?", "s")

    /// Removes them. A tick late: SwiftUI installs its menus after this delegate is asked, and
    /// rewrites only what it knows, so the removal would not stick from applicationDidFinishLaunching.
    /// (Again a second later for the items it adds while opening.)
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.prune() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.prune() }
    }

    private func prune() {
        guard let main = NSApp.mainMenu else { return }
        for (title, list) in [("File", Self.fileMenu), ("Edit", Self.editMenu), ("View", Self.viewMenu),
                              ("Window", Self.windowMenu), ("Help", Self.helpMenu)] {
            guard let entry = main.item(withTitle: title), let menu = entry.submenu else { continue }
            list(menu)
            if menu.items.isEmpty {
                main.removeItem(entry)
            } else {
                // SwiftUI leaves the parent disabled while its own items are checked for it
                entry.isEnabled = true; menu.autoenablesItems = false
            }
        }
        if let app = main.items.first?.submenu { Self.appMenu(app) }
    }
}

/// Removes the items of a menu that take one of these keys, by their key equivalent ("w":
/// Command-W, "W": Command-Shift-W, "": the separators).
@MainActor
struct MenuItemList {
    private let keys: Set<String>
    init(_ keys: String...) { self.keys = Set(keys) }
    func callAsFunction(_ menu: NSMenu) {
        for item in menu.items where keys.contains(key(item)) { menu.removeItem(item) }
    }

    /// The key and the modifiers as the set spells them: Shift makes it an upper-case key, Option
    /// and Control get a ! before it, nothing else is in the app's menus.
    private func key(_ item: NSMenuItem) -> String {
        let mask = item.keyEquivalentModifierMask
        var s = ""
        if mask.contains(.option) { s += "!" }
        if mask.contains(.control) { s += "^" }
        return s + (mask.contains(.shift) ? item.keyEquivalent.uppercased() : item.keyEquivalent)
    }
}
