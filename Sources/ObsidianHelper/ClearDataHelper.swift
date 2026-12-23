import AppKit
import ObsidianCore
import ObsidianUI
import SwiftUI

/// Patch 027 opens the helper with `--clear-data <launcher pid>`, which shows this window.
@MainActor
final class ClearDataHelper: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let request: ClearDataRequest
    private var runner: ClearDataRunner?
    private var window: NSWindow?

    private static let show = Notification.Name("\(BundleInfo.helperID).clear-data.show")

    /// Each click on Clear Data… opens a new copy of this app. The first holds this lock for
    /// as long as it runs; later copies bring its window forward and quit.
    static func claimWindow() -> Bool {
        let lock = URL(filePath: NSTemporaryDirectory()).appending(path: "\(BundleInfo.helperID).clear-data.lock")
        let fd = open(lock.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return true }
        close(fd)
        return false
    }

    static func showExistingWindow() {
        DistributedNotificationCenter.default().postNotificationName(show, object: nil, userInfo: nil,
                                                                     deliverImmediately: true)
    }

    init(_ request: ClearDataRequest) { self.request = request }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let app = Helper.hostApp() else { return }
        let runner = ClearDataRunner(request, app: app.bundleURL)
        self.runner = runner
        let window = NSWindow(contentViewController: NSHostingController(rootView: ClearDataView(runner: runner)))
        window.title = "Clear Data"
        window.styleMask = [.titled, .closable]
        window.delegate = self
        window.center()
        self.window = window
        bringForward()
        Helper.follow(request.launcher) { window.orderFrontRegardless() }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showAgain),
                                                            name: Self.show, object: nil)
    }

    // Patch 027 yields activation to this app; even if macOS declines, show the window in front.
    private func bringForward() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    @objc private func showAgain(_ note: Notification) { bringForward() }

    /// Closing is Cancel, but not once the launcher is asked to quit: stopping halfway would
    /// leave some files removed and nothing open.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let runner else { return true }
        return runner.window.choosing || runner.window.phase == .failed
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }
}

/// Runs what ClearDataWindow decides.
@Observable @MainActor
final class ClearDataRunner {
    private(set) var window: ClearDataWindow
    /// The Obsidian Games app this helper is in: it opens again afterward.
    private let app: URL

    init(_ request: ClearDataRequest, app: URL) {
        window = ClearDataWindow(request)
        self.app = app
    }

    func send(_ input: ClearDataWindow.Input) {
        for effect in window.handle(input) { run(effect) }
    }

    private func run(_ effect: ClearDataWindow.Effect) {
        switch effect {
        case .closeLauncher(let pid):
            // The clear itself waits for Wine and says so if the launcher or the game keeps running.
            if !Helper.quit(pid, then: { self.send(.launcherClosed) }) { send(.launcherClosed) }
        case .perform(let action):
            AppActions.perform(action, event: { self.send(.event($0)) }, failed: { self.send(.failed($0)) },
                               finished: { _ in self.send(.finished) })
        case .reopen: AppActions.relaunch(app) { self.send(.reopenFailed) }
        case .terminate: NSApp.terminate(nil)
        }
    }
}

/// Nothing is removed until Remove.
struct ClearDataView: View {
    let runner: ClearDataRunner

    var body: some View {
        let window = runner.window
        VStack(alignment: .leading, spacing: 14) {
            header("trash", "Clear Data",
                   "Quit the game first. Remove closes Obsidian Games, then removes what you check.")
            GroupBox {
                ClearDataList(isOn: { item in
                    Binding(get: { runner.window.selection.contains(item) }, set: { _ in runner.send(.toggle(item)) })
                }, disabled: !window.choosing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            if window.progress.phase.isEmpty {
                Text(window.selection.contains(.game)
                     ? "The installer opens afterward." : "Obsidian Games opens again afterward.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            progress(window)
            HStack {
                if window.phase == .failed {
                    Button("Open Obsidian Games") { runner.send(.reopen) }.keyboardShortcut(.defaultAction)
                    Spacer()
                    Button("Quit") { runner.send(.cancel) }
                } else {
                    Button("Cancel") { runner.send(.cancel) }
                        .keyboardShortcut(.cancelAction)
                        .disabled(!window.choosing)
                    Spacer()
                    Button("Remove", role: .destructive) { runner.send(.clear) }
                        .disabled(!window.canClear)
                }
            }
        }
        .padding(20)
        .frame(width: 540)
        .task { NSApp.activate() }
    }

    @ViewBuilder private func progress(_ window: ClearDataWindow) -> some View {
        let progress = window.progress
        if !progress.phase.isEmpty {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text(progress.phase).font(.headline)
                    if window.phase == .closing || window.phase == .clearing {
                        ProgressView().progressViewStyle(.linear)
                    }
                    if !progress.step.isEmpty { Text(progress.step).font(.callout).foregroundStyle(.secondary) }
                    if !progress.warning.isEmpty { Notice(text: progress.warning, tint: .orange) }
                    if progress.failed { Notice(text: progress.problem) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        }
    }
}
