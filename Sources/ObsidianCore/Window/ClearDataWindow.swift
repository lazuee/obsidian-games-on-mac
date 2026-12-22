import Foundation

/// The launcher's Clear Data… button (patch 027) opens the app with
/// `--clear-data <launcher pid>`. The app then clears instead of launching.
package struct ClearDataRequest: Equatable, Sendable {
    package static let flag = "--clear-data"
    /// Quit before anything is removed. Nil when no launcher asked.
    package let launcher: pid_t?

    package init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.flag) else { return nil }
        let next = arguments.dropFirst(index + 1).first.flatMap { pid_t($0) }
        launcher = next.flatMap { $0 > 1 && $0 != getpid() ? $0 : nil }
    }
}

/// What the Clear Data window knows and decides. Like InstallerWindow, the app
/// sends what happens and runs the Effects it gets back.
package struct ClearDataWindow: Sendable {
    package enum Phase: Equatable, Sendable { case choosing, closing, clearing, failed, finished }

    package enum Input: Sendable {
        case toggle(DataItem)
        case clear
        case cancel
        /// The launcher quit, or did not exist.
        case launcherClosed
        case event(InstallEvent)
        /// The action threw. `finished` follows.
        case failed(String)
        case finished
        case reopen
        case reopenFailed
    }

    package enum Effect: Equatable, Sendable {
        /// Quit the launcher the way its Quit item does; answer `launcherClosed`.
        case closeLauncher(pid_t)
        /// Run the action, sending its events, then `failed` if it threw, then `finished`.
        case perform(Action)
        /// Open a new instance of the app and quit; answer `reopenFailed` if it can't. With the
        /// game kept it opens the launcher, without it the installer.
        case reopen
        case terminate
    }

    package let launcher: pid_t?
    package private(set) var selection: Set<DataItem> = []
    package private(set) var phase = Phase.choosing
    package private(set) var progress = InstallProgress()

    package init(_ request: ClearDataRequest) {
        launcher = request.launcher
    }

    package var choosing: Bool { phase == .choosing }
    package var canClear: Bool { choosing && !selection.isEmpty }

    package mutating func handle(_ input: Input) -> [Effect] {
        switch input {
        case .toggle(let item):
            guard choosing else { return [] }
            if selection.remove(item) == nil { selection.insert(item) }
            return []
        case .clear:
            guard canClear else { return [] }
            phase = .closing
            progress = .starting
            progress.apply(.phase("Closing Obsidian Games"))
            guard let launcher else { return handle(.launcherClosed) }
            return [.closeLauncher(launcher)]
        case .cancel:
            return choosing || phase == .failed ? [.terminate] : []
        case .launcherClosed:
            guard phase == .closing else { return [] }
            phase = .clearing
            return [.perform(.clearData(selection))]
        case .event(let event):
            progress.apply(event)
            return []
        case .failed(let message):
            progress.fail(message)
            return []
        case .finished:
            guard phase == .clearing else { return [] }
            phase = progress.failed ? .failed : .finished
            return progress.failed ? [] : [.reopen]
        case .reopen:
            return phase == .failed ? [.reopen] : []
        case .reopenFailed:
            phase = .failed
            progress.fail("Could not open Obsidian Games. Open it from Applications.")
            return []
        }
    }
}
