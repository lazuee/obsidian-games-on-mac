import AppKit
import ObsidianCore
import Observation

/// Runs what ClearDataWindow decides.
@Observable @MainActor
package final class ClearDataRunner {
    package private(set) var window: ClearDataWindow
    /// The Obsidian Games app this helper is in: it opens again afterward.
    private let app: URL

    package init(_ request: ClearDataRequest, app: URL) {
        window = ClearDataWindow(request)
        self.app = app
    }

    package func send(_ input: ClearDataWindow.Input) {
        for effect in window.handle(input) { run(effect) }
    }

    private func run(_ effect: ClearDataWindow.Effect) {
        switch effect {
        case .closeLauncher(let pid): closeLauncher(pid)
        case .perform(let action):
            AppActions.perform(action, event: { self.send(.event($0)) }, failed: { self.send(.failed($0)) },
                               finished: { _ in self.send(.finished) })
        case .reopen: AppActions.relaunch(app) { self.send(.reopenFailed) }
        case .terminate: NSApp.terminate(nil)
        }
    }

    /// Quit it the way its Quit item does, so Wine shuts down with it (patch 029). The clear
    /// itself waits for Wine and says so if the launcher or the game keeps running.
    private func closeLauncher(_ pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return send(.launcherClosed) }
        app.terminate()
        Task {
            for _ in 0..<100 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(200)) }
            send(.launcherClosed)
        }
    }
}
