import Foundation

/// What the app's window knows and decides. The app sends each thing that
/// happens as an Input and runs the Effects it gets back, feeding their results
/// in as more Inputs. Deciding reads nothing and starts nothing.
///
/// A ready bottle never gets a window: the app becomes Wine before one shows.
package struct InstallerWindow: Sendable {
    package enum Input: Sendable {
        /// The app opened and read the bottle. `updated` is set when an update
        /// opened it to sync.
        case opened(EngineStatus, updated: Bool, wineRunning: Bool)
        /// Reading the bottle or the launch the app opened with failed.
        case failedToOpen(String, status: EngineStatus?)
        /// The user chose another engine: the bottle reads differently now.
        case engineChosen(EngineStatus)
        /// The window showed.
        case appeared
        case start(Action)
        case event(InstallEvent)
        /// The action threw. Its status comes with `finished`.
        case failed(String)
        /// The action ended. `fresh` is the status it left the bottle in.
        case finished(Action, fresh: EngineStatus?)
        case launch
        case handedOff
        case launchFailed(String)
        case picked(URL)
        case setupChecked(URL, problem: String?)
        case found(URL?)
        case relaunch
        case relaunchFailed
    }

    package enum Effect: Equatable, Sendable {
        /// Run the action off the main actor, sending its events, then `failed`
        /// if it threw, then `finished`.
        case perform(Action)
        /// Start the launcher through the helper; answer `handedOff` or `launchFailed`.
        case handOff
        case terminate
        /// Answer `setupChecked` with `Setup.problem(_:)`.
        case checkSetup(URL)
        /// Answer `found` with `Setup.findDownload(in:)`.
        case findDownload
        case reveal(URL)
        /// Keep the launch failure for the next open, or forget it with nil.
        case remember(launchFailure: String?)
        /// Open a new instance of the app and quit; answer `relaunchFailed` if it can't.
        case relaunch
    }

    enum Phase: Equatable, Sendable {
        case idle, working(Action), launching, launched
    }

    private(set) var status: EngineStatus?
    private(set) var wineRunning = false
    private(set) var setupFile: URL?
    private(set) var setupProblem: String?
    private(set) var checkingSetup = false
    private(set) var progress = InstallProgress()
    private(set) var launchFailure: String
    private(set) var phase = Phase.idle
    private(set) var synced = false
    private var lastAction: Action?
    /// Set when an update opened the app to sync: launch once the sync succeeds.
    private var launchAfterSync = false
    private var logs: URL?

    package init(lastLaunchFailure: String = "") {
        launchFailure = lastLaunchFailure
    }

    var failed: Bool { progress.failed }
    /// Running an action, not launching.
    var busy: Bool { if case .working = phase { true } else { false } }
    /// Busy with the engine or the game, not with logs or an uninstall.
    var installing: Bool {
        switch phase {
        case .working(.engine), .working(.game): true
        default: false
        }
    }
    /// Nothing else may start.
    var working: Bool { phase != .idle }
    /// Collected logs keep their Done box: it says where the zip went.
    var showResult: Bool { lastAction == .collectLogs }

    package mutating func handle(_ input: Input) -> [Effect] {
        switch input {
        case .opened(let status, let updated, let wineRunning):
            self.status = status
            self.wineRunning = wineRunning
            // Only an update syncs on its own: an ordinary open that is out of
            // sync shows the window, so the user chooses when Wine stops.
            guard !status.ready, status.needsSync, updated else { return [] }
            launchAfterSync = true
            return handle(.start(.sync))
        case .failedToOpen(let message, let status):
            self.status = status
            failToOpen(message)
            return []
        case .engineChosen(let status):
            guard !working else { return [] }
            self.status = status
            // A failure on the old engine must not offer Open Anyway on the new one.
            if failed { progress = InstallProgress() }
            launchFailure = ""
            return [.remember(launchFailure: nil)]
        case .appeared:
            return lookForDownload()
        case .start(let action):
            guard !working else { return [] }
            phase = .working(action)
            progress = .starting
            lastAction = action
            logs = nil
            return [.perform(action)]
        case .event(let event):
            progress.apply(event)
            if case .working(.collectLogs) = phase, case .done(let zip) = event { logs = URL(filePath: zip) }
            return []
        case .failed(let message):
            progress.fail(message)
            return []
        case .finished(let action, let fresh):
            return finish(action, fresh: fresh)
        case .launch:
            guard !working else { return [] }
            phase = .launching
            launchFailure = ""
            return [.remember(launchFailure: nil), .handOff]
        case .handedOff:
            phase = .launched
            return [.terminate]
        case .launchFailed(let message):
            phase = .idle
            failToOpen(message)
            return [.remember(launchFailure: message)]
        case .picked(let file):
            setupFile = file
            launchFailure = ""
            setupProblem = nil
            checkingSetup = true
            return [.checkSetup(file)]
        case .setupChecked(let file, let problem):
            guard setupFile == file else { return [] }
            setupProblem = problem
            checkingSetup = false
            return []
        case .found(let file):
            guard let file, setupFile == nil, !working, status?.game == false else { return [] }
            return handle(.picked(file))
        case .relaunch:
            return [.relaunch]
        case .relaunchFailed:
            progress.fail("Could not reopen Obsidian Games. Open the app again.")
            return []
        }
    }

    private mutating func finish(_ action: Action, fresh: EngineStatus?) -> [Effect] {
        var effects: [Effect] = []
        switch action {
        case .sync:
            if !failed {
                synced = true
                let next = launchAfterSync ? "Opening Obsidian Games…" : "Relaunch to open Obsidian Games again."
                progress.apply(.phase("Sync finished"))
                progress.apply(.step(next))
                wineRunning = false
            }
        case .collectLogs:
            if let logs { effects.append(.reveal(logs)) }
        default:
            status = fresh
            if !failed { launchFailure = "" }
        }
        phase = .idle
        if case .sync = action, launchAfterSync {
            launchAfterSync = false
            if !failed { effects += handle(.launch) }
        }
        return effects + lookForDownload()
    }

    private func lookForDownload() -> [Effect] {
        status?.game == false && setupFile == nil ? [.findDownload] : []
    }

    /// Direct startup and a retry from the installer share one notice. Before
    /// status is known and in the Sync window, only the progress box is visible.
    private mutating func failToOpen(_ message: String) {
        if let status, !status.needsSync {
            launchFailure = message
        } else {
            launchFailure = ""
            progress.fail(message)
        }
    }
}
