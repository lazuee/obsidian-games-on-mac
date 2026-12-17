import AppKit
import ObsidianCore
import Observation

@Observable @MainActor
final class Runner {
    private(set) var status: EngineStatus?
    private(set) var wineRunning = false
    private(set) var setupFile: URL?
    private(set) var setupProblem = ""
    private(set) var checkingSetup = false
    private(set) var launchFailure = UserDefaults.standard.string(forKey: BundleInfo.Defaults.lastLaunchFailure) ?? ""
    private(set) var launching = false
    private(set) var launched = false
    private(set) var busy = false
    /// Busy with the engine or the game, not with logs or an uninstall.
    private(set) var installing = false
    private(set) var phase = ""
    private(set) var step = ""
    private(set) var fraction: Double?
    private(set) var problem = ""
    private(set) var warning = ""
    private(set) var done = false
    private(set) var synced = false
    private(set) var showResult = false
    /// Set when an update opened the app to sync: launch once the sync succeeds.
    private var launchAfterSync = false
    var failed: Bool { !problem.isEmpty }
    var working: Bool { busy || launching || launched }

    init() {
        // A ready installation becomes Wine before SwiftUI creates a window.
        do {
            // Cleared before launch(), which never returns. --sync-after-update
            // comes from the old patch 028 updater (v1.0.0, v1.0.1).
            let updated = CommandLine.arguments.contains("--sync-after-update")
                || UserDefaults.standard.bool(forKey: BundleInfo.Defaults.syncAfterUpdate)
            UserDefaults.standard.removeObject(forKey: BundleInfo.Defaults.syncAfterUpdate)
            let installer = try Installer()
            let state = installer.status()
            status = state
            if state.ready { try installer.launch() }
            wineRunning = installer.wineRunning
            // Sync takes a while (it stops Wine first): run it in the Out of
            // sync window, with progress, instead of before any window shows.
            if state.needsSync && updated {
                launchAfterSync = true
                start(.sync)
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    func findDownload() async {
        guard status?.game == false, setupFile == nil else { return }
        let candidate = await Task.detached { Setup.findDownload() }.value
        if let candidate, setupFile == nil, !working, status?.game == false { pick(candidate) }
    }

    func pick(_ file: URL) {
        setupFile = file
        launchFailure = ""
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
        reset()
        if case .collectLogs = action { showResult = true }

        // Keep file work off the main actor. One ordered stream delivers the
        // final event after every progress update, even for very short actions.
        let (stream, events) = AsyncThrowingStream<InstallEvent, Error>.makeStream()
        let worker = Task.detached(priority: .userInitiated) { () -> EngineStatus? in
            do {
                let installer = try Installer { events.yield($0) }
                try installer.perform(action)
                events.finish()
                switch action {
                case .sync, .collectLogs: return nil
                default: return installer.status()
                }
            } catch {
                events.finish(throwing: error)
                return try? Installer().status()
            }
        }
        Task {
            do {
                for try await event in stream { update(event) }
            } catch { fail(error.localizedDescription) }
            let fresh = await worker.value
            switch action {
            case .sync:
                if !failed {
                    synced = true
                    phase = "Sync finished"
                    step = launchAfterSync ? "Opening Obsidian Games…" : "Relaunch to open Obsidian Games again."
                    wineRunning = false
                }
            case .collectLogs: break
            default:
                status = fresh
                if !failed { launchFailure = "" }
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

    private func reset() {
        done = false
        step = ""
        phase = "Starting"
        fraction = nil
        warning = ""
        problem = ""
        showResult = false
    }

    private func update(_ event: InstallEvent) {
        switch event {
        case .phase(let text): phase = text; step = ""; fraction = nil
        case .step(let text): step = text; fraction = nil
        case .warning(let text): warning = text
        case .download(let bytes, let total):
            fraction = Double(bytes) / Double(total)
            step = "Downloading Wine engine (\(bytes / 1_048_576) of \(total / 1_048_576) MB)"
        case .done(let text):
            done = true
            phase = "Done"
            step = text
            fraction = nil
        }
    }

    private func fail(_ text: String) {
        problem = text
        phase = "Failed"
        step = ""
        done = false
        fraction = nil
    }

    func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("OG_") }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
                NSApp.terminate(nil)
            } catch { fail("Could not reopen Obsidian Games. Open the app again.") }
        }
    }

    // Button launches keep the installer alive until Wine has taken over.
    // The helper redirects Wine to its own log before exec, so only startup
    // errors go to this pipe.
    func launch() {
        guard !working else { return }
        launching = true
        launchFailure = ""
        UserDefaults.standard.removeObject(forKey: BundleInfo.Defaults.lastLaunchFailure)
        Task {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = Paths.ogctl
            process.arguments = ["launch"]
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                try await Task.sleep(for: .seconds(3))
                launching = false
                launched = true
                if process.isRunning || process.terminationStatus == 0 {
                    NSApp.terminate(nil)
                    return
                }
                let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                launchFailure = text.isEmpty ? "The launcher stopped. Collect Logs and check wine.log."
                    : text.replacingOccurrences(of: "@error ", with: "")
            } catch { launchFailure = error.localizedDescription }
            launching = false
            launched = false
            UserDefaults.standard.set(launchFailure, forKey: BundleInfo.Defaults.lastLaunchFailure)
            if status?.needsSync == true { fail(launchFailure) }
        }
    }
}
