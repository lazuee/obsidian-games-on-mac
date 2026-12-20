import AppKit
import ObsidianCore
import ObsidianUI
import Observation

/// Runs what InstallerWindow decides: the actions, the launch and AppKit.
@Observable @MainActor
final class Runner {
    private let locations = Paths.locations
    private let handoff = LaunchHandoff(helper: Paths.ogctl)
    private var window: InstallerWindow
    var screen: InstallerScreen { window.screen }
    let engines = Paths.build.engines.available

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

    /// Saves the engine to config.conf and shows what the bottle needs for it.
    func choose(engine id: String) {
        guard screen.canChooseEngine, id != screen.engineID else { return }
        do {
            try Installer(locations, Paths.build).choose(engine: id)
            send(.engineChosen(try Installer(locations, Paths.build).status()))
        } catch {
            send(.failed(error.localizedDescription))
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
        case .relaunch: AppActions.relaunch { self.send(.relaunchFailed) }
        }
    }

    private func perform(_ action: Action) {
        AppActions.perform(action, event: { self.send(.event($0)) }, failed: { self.send(.failed($0)) },
                           finished: { self.send(.finished(action, fresh: $0)) })
    }
}
