import AppKit
import ObsidianCore
import Observation

@Observable @MainActor
final class Runner {
    private let locations = Paths.locations
    private let handoff = LaunchHandoff(helper: Paths.ogctl)
    private(set) var status: EngineStatus?
    private(set) var wineRunning = false
    private(set) var setupFile: URL?
    private(set) var setupProblem = ""
    private(set) var checkingSetup = false
    private var feedback = InstallerFeedback(
        lastLaunchFailure: UserDefaults.standard.string(forKey: BundleInfo.Defaults.lastLaunchFailure) ?? "")
    private(set) var launching = false
    private(set) var launched = false
    private(set) var busy = false
    /// Busy with the engine or the game, not with logs or an uninstall.
    private(set) var installing = false
    private(set) var synced = false
    private(set) var showResult = false
    /// Set when an update opened the app to sync: launch once the sync succeeds.
    private var launchAfterSync = false
    var progress: InstallProgress { feedback.progress }
    var launchFailure: String { feedback.launchFailure }
    var failed: Bool { progress.failed }
    var working: Bool { busy || launching || launched }

    init() {
        // A ready installation becomes Wine before SwiftUI creates a window.
        do {
            // Cleared before launch(from:), which never returns. --sync-after-update
            // comes from the old patch 028 updater (v1.0.0, v1.0.1).
            let updated = CommandLine.arguments.contains("--sync-after-update")
                || UserDefaults.standard.bool(forKey: BundleInfo.Defaults.syncAfterUpdate)
            UserDefaults.standard.removeObject(forKey: BundleInfo.Defaults.syncAfterUpdate)
            let installer = try Installer(locations, Paths.build)
            let state = installer.status()
            status = state
            let opening = AppOpening.decide(ready: state.ready, needsSync: state.needsSync, updated: updated)
            if opening == .launch { try installer.launch(from: .appOpen(state)) }
            wineRunning = installer.wineRunning
            // Sync takes a while (it stops Wine first): run it in the Out of
            // sync window, with progress, instead of before any window shows.
            if opening == .syncThenLaunch {
                launchAfterSync = true
                start(.sync)
            }
        } catch {
            feedback.failToOpen(error.localizedDescription, status: status)
        }
    }

    func findDownload() async {
        guard status?.game == false, setupFile == nil else { return }
        let locations = locations
        let candidate = await Task.detached { Setup.findDownload(in: locations) }.value
        if let candidate, setupFile == nil, !working, status?.game == false { pick(candidate) }
    }

    func pick(_ file: URL) {
        setupFile = file
        feedback.clearLaunchFailure()
        setupProblem = ""
        checkingSetup = true
        Task {
            let result = await Task.detached { Setup.problem(file) }.value
            guard setupFile == file else { return }
            setupProblem = result
            checkingSetup = false
        }
    }

    func start(_ action: Action) {
        guard !working else { return }
        busy = true
        switch action {
        case .engine, .game: installing = true
        default: installing = false
        }
        feedback.progress = .starting
        showResult = false
        if case .collectLogs = action { showResult = true }

        // Keep file work off the main actor. One ordered stream delivers the
        // final event after every progress update, even for very short actions.
        let (stream, events) = AsyncThrowingStream<InstallEvent, Error>.makeStream()
        let locations = locations
        let worker = Task.detached(priority: .userInitiated) { () -> EngineStatus? in
            do {
                let status = try Installer(locations, Paths.build) { events.yield($0) }.perform(action)
                events.finish()
                return status
            } catch {
                events.finish(throwing: error)
                return try? Installer(locations, Paths.build).status()
            }
        }
        Task {
            var logs: URL?
            do {
                for try await event in stream {
                    feedback.progress.apply(event)
                    if case .collectLogs = action, case .done(let zip) = event { logs = URL(filePath: zip) }
                }
            } catch { feedback.progress.fail(error.localizedDescription) }
            let fresh = await worker.value
            switch action {
            case .sync:
                if !failed {
                    synced = true
                    let next = launchAfterSync ? "Opening Obsidian Games…" : "Relaunch to open Obsidian Games again."
                    feedback.progress.apply(.phase("Sync finished"))
                    feedback.progress.apply(.step(next))
                    wineRunning = false
                }
            case .collectLogs:
                if let logs { NSWorkspace.shared.activateFileViewerSelecting([logs]) }
            default:
                status = fresh
                if !failed { feedback.clearLaunchFailure() }
            }
            busy = false
            installing = false
            if case .sync = action, launchAfterSync {
                launchAfterSync = false
                if !failed { launch() }
            }
            if status?.game == false { await findDownload() }
        }
    }

    func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("OG_") }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
                NSApp.terminate(nil)
            } catch { feedback.progress.fail("Could not reopen Obsidian Games. Open the app again.") }
        }
    }

    func launch() {
        guard !working else { return }
        launching = true
        feedback.clearLaunchFailure()
        UserDefaults.standard.removeObject(forKey: BundleInfo.Defaults.lastLaunchFailure)
        Task {
            do {
                try await handoff.launch()
                launching = false
                launched = true
                NSApp.terminate(nil)
            } catch {
                launching = false
                let message = error.localizedDescription
                feedback.failToOpen(message, status: status)
                UserDefaults.standard.set(message, forKey: BundleInfo.Defaults.lastLaunchFailure)
            }
        }
    }
}
