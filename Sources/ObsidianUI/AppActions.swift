import AppKit
import ObsidianCore

/// The work the windows hand to AppKit and to the installer.
@MainActor
package enum AppActions {
    /// Runs the action off the main actor. One ordered stream delivers the final event after
    /// every progress update, even for very short actions. `finished` gets the bottle's status.
    package static func perform(_ action: Action, event: @escaping (InstallEvent) -> Void,
                                failed: @escaping (String) -> Void, finished: @escaping (EngineStatus?) -> Void) {
        let (stream, events) = AsyncThrowingStream<InstallEvent, Error>.makeStream()
        let locations = Paths.locations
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
                for try await item in stream { event(item) }
            } catch { failed(error.localizedDescription) }
            finished(await worker.value)
        }
    }

    /// Opens a new instance of the app, which reads the bottle afresh, and quits this one.
    package static func relaunch(failed: @escaping () -> Void) {
        let app = Bundle.main.bundleURL
        // Since macOS 14 an app opened from the background only becomes active if this one yields
        // first. The launcher it becomes doesn't show its window until it is active.
        if let id = Bundle(url: app)?.bundleIdentifier { NSApp.yieldActivation(toApplicationWithBundleIdentifier: id) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = true
        config.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("OG_") }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
                NSApp.terminate(nil)
            } catch { failed() }
        }
    }
}
