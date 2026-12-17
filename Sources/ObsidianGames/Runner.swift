import AppKit
import ObsidianCore
import Observation

/// Runs what InstallerWindow decides: the actions, the launch and AppKit.
@Observable @MainActor
final class Runner {
    private let locations = Paths.locations
    private let handoff = LaunchHandoff(helper: Paths.ogctl)
    private(set) var window: InstallerWindow

    var status: EngineStatus? { window.status }
    var wineRunning: Bool { window.wineRunning }
    var setupFile: URL? { window.setupFile }
    var setupProblem: String { window.setupProblem }
    var checkingSetup: Bool { window.checkingSetup }
    var launching: Bool { window.phase == .launching }
    var launched: Bool { window.phase == .launched }
    var busy: Bool { window.busy }
    var installing: Bool { window.installing }
    var synced: Bool { window.synced }
    var showResult: Bool { window.showResult }
    var progress: InstallProgress { window.progress }
    var launchFailure: String { window.launchFailure }
    var failed: Bool { window.failed }
    var working: Bool { window.working }

    init() {
        window = InstallerWindow(
            lastLaunchFailure: UserDefaults.standard.string(forKey: BundleInfo.Defaults.lastLaunchFailure) ?? "")
        // Cleared before launch(from:), which never returns. --sync-after-update
        // comes from the old patch 028 updater (v1.0.0, v1.0.1).
        let updated = CommandLine.arguments.contains("--sync-after-update")
            || UserDefaults.standard.bool(forKey: BundleInfo.Defaults.syncAfterUpdate)
        UserDefaults.standard.removeObject(forKey: BundleInfo.Defaults.syncAfterUpdate)
        var status: EngineStatus?
        do {
            let installer = try Installer(locations, Paths.build)
            let state = installer.status()
            status = state
            // A ready installation becomes Wine before SwiftUI creates a window.
            if state.ready { try installer.launch(from: .appOpen(state)) }
            send(.opened(state, updated: updated, wineRunning: installer.wineRunning))
        } catch {
            send(.failedToOpen(error.localizedDescription, status: status))
        }
    }

    func send(_ input: InstallerWindow.Input) {
        for effect in window.handle(input) { run(effect) }
    }

    private func run(_ effect: InstallerWindow.Effect) {
        switch effect {
        case .perform(let action): perform(action)
        case .handOff:
            Task {
                do {
                    try await handoff.launch()
                    send(.handedOff)
                } catch { send(.launchFailed(error.localizedDescription)) }
            }
        case .terminate: NSApp.terminate(nil)
        case .checkSetup(let file):
            Task {
                let problem = await Task.detached { Setup.problem(file) }.value
                send(.setupChecked(file, problem: problem))
            }
        case .findDownload:
            let locations = locations
            Task { send(.found(await Task.detached { Setup.findDownload(in: locations) }.value)) }
        case .reveal(let file): NSWorkspace.shared.activateFileViewerSelecting([file])
        case .remember(let failure):
            if let failure { UserDefaults.standard.set(failure, forKey: BundleInfo.Defaults.lastLaunchFailure) }
            else { UserDefaults.standard.removeObject(forKey: BundleInfo.Defaults.lastLaunchFailure) }
        case .relaunch: relaunch()
        }
    }

    private func perform(_ action: Action) {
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
            do {
                for try await event in stream { send(.event(event)) }
            } catch { send(.failed(error.localizedDescription)) }
            send(.finished(action, fresh: await worker.value))
        }
    }

    private func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("OG_") }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
                NSApp.terminate(nil)
            } catch { send(.relaunchFailed) }
        }
    }
}
