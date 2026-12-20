import Foundation

/// What the window shows of an InstallerWindow: which screen, its rows,
/// notices and buttons. The app only lays it out.
package struct InstallerScreen: Equatable, Sendable {
    package enum Kind: Equatable, Sendable { case checking, failedToCheck, outOfSync, installer }

    /// `choose` and `uninstall` stay in the app: a file panel and a confirmation.
    package enum Command: Equatable, Sendable { case start(Action), launch, relaunch, choose, uninstall }

    package struct Button: Equatable, Sendable {
        package let title: String
        package let enabled: Bool
        /// Nil while there is nothing to run yet.
        package let command: Command?
    }

    package struct Step: Equatable, Sendable {
        package let title, detail: String
        package let done: Bool
        /// The step the next click starts.
        package let current: Bool
    }

    package struct Notice: Equatable, Sendable {
        package let text: String
        /// A warning, not an error.
        package let warning: Bool
    }

    package let kind: Kind
    package var engineID = ""
    package var canChooseEngine = false
    package var steps: [Step] = []
    /// What a sync updates.
    package var changes: [String] = []
    package var notices: [Notice] = []
    /// The default button.
    package var primary: Button?
    package var secondary: Button?
    package var trailing: [Button] = []
    /// Nil hides the progress box.
    package var progress: InstallProgress?
    /// An action runs: show activity when there is no fraction.
    package var busy = false
}

extension InstallerWindow {
    package var screen: InstallerScreen {
        guard let status else {
            guard failed else { return InstallerScreen(kind: .checking) }
            var screen = InstallerScreen(kind: .failedToCheck)
            screen.progress = progressBox(finished: true)
            return screen
        }
        var screen = status.needsSync ? syncScreen(status) : installerScreen(status)
        screen.engineID = status.id
        if let warning = status.experimentalWarning {
            // The sync screen has no engine row to identify the selection.
            let subject = status.needsSync ? status.title : "This engine"
            screen.notices.append(.init(text: "\(subject) is experimental. \(warning)", warning: true))
        }
        return screen
    }

    private func progressBox(finished: Bool) -> InstallProgress? {
        !progress.phase.isEmpty && (finished || !progress.done || progress.failed) ? progress : nil
    }

    private var collectLogs: InstallerScreen.Button {
        .init(title: "Collect Logs", enabled: !working, command: .start(.collectLogs))
    }

    private func syncScreen(_ status: EngineStatus) -> InstallerScreen {
        var screen = InstallerScreen(kind: .outOfSync, changes: status.unpatched, busy: busy)
        if wineRunning && !busy {
            screen.notices = [.init(text: "Obsidian Games or Wine is still running. Sync closes it first.", warning: true)]
        }
        screen.progress = progressBox(finished: true)
        if synced {
            screen.primary = .init(title: "Relaunch", enabled: !working, command: .relaunch)
        } else {
            let count = status.unpatched.count
            screen.primary = .init(title: "Sync \(count) item\(count == 1 ? "" : "s")", enabled: !working,
                                   command: .start(.sync))
            if failed { screen.secondary = .init(title: "Open Anyway", enabled: !working, command: .launch) }
        }
        screen.trailing = [collectLogs]
        return screen
    }

    private func installerScreen(_ status: EngineStatus) -> InstallerScreen {
        let engine = status.engine, game = status.game
        var screen = InstallerScreen(kind: .installer, canChooseEngine: !working, busy: busy)
        let setupDetail = setupFile.map { "\($0.lastPathComponent)\(setupProblem == nil ? "" : " — not accepted")" }
        screen.steps = [
            .init(title: "1. Wine engine",
                  detail: status.title + (engine ? " — Installed"
                      : game ? "\nRestores Wine without reinstalling the game."
                      : "\nDownloads and sets up Wine."),
                  done: engine, current: !engine),
            .init(title: "2. Obsidian Games files",
                  detail: game ? "Installed in C:\\ObsidianGames\\RosOrigin."
                      : setupDetail ?? "Download the installer zip, then choose it here.",
                  done: game, current: engine && !game),
        ]
        screen.progress = progressBox(finished: showResult)
        screen.notices = [setupProblem ?? "", launchFailure].filter { !$0.isEmpty }.map { .init(text: $0, warning: false) }
        // One button, in order: the engine, then the game (it needs a chosen file), then Launch.
        if !engine || !game {
            let title = installing ? "Installing…" : engine && checkingSetup ? "Checking…"
                : engine ? "Run Installer" : "Install Engine"
            let command: InstallerScreen.Command? = !engine ? .start(.engine) : setupFile.map { .start(.game($0)) }
            let blocked = engine && (checkingSetup || setupFile == nil || setupProblem != nil)
            screen.primary = .init(title: title, enabled: !busy && !blocked, command: command)
            // Gone while it installs.
            if engine && !busy { screen.secondary = .init(title: "Choose File…", enabled: true, command: .choose) }
        } else {
            let title = phase == .launching ? "Launching…" : phase == .launched ? "Launched" : "Launch"
            screen.primary = .init(title: title, enabled: !working, command: .launch)
        }
        screen.trailing = [.init(title: "Uninstall…", enabled: !working, command: .uninstall), collectLogs]
        return screen
    }
}
