import Foundation

/// What the app does as it opens, before any window shows.
package enum AppOpening: Equatable, Sendable {
    /// Become the launcher without a window.
    case launch
    /// Show the Out of sync window, sync with progress, then launch.
    case syncThenLaunch
    case showWindow

    /// Only an update syncs on its own: an ordinary open that is out of sync
    /// shows the window, so the user chooses when Wine stops.
    package static func decide(ready: Bool, needsSync: Bool, updated: Bool) -> Self {
        if ready { return .launch }
        return needsSync && updated ? .syncThenLaunch : .showWindow
    }
}
