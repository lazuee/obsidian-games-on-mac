import Foundation

package struct EngineStatus: Sendable, CustomStringConvertible {
    package enum Patches: String, Sendable { case engine, update, ok }
    package let title, name: String
    package let engine, game, server: Bool
    package let patches: Patches
    package let unpatched: [String]
    package var needsSync: Bool { game && patches == .update }
    package var ready: Bool { engine && game && patches == .ok }

    /// The key=value lines of the shell releases' `build.sh status`, kept as
    /// they were: `ready=yes` means the engine and game are installed, even
    /// when `patches=update` says a sync is due. The `ready` property also
    /// requires that sync.
    package var description: String {
        var lines = ["engine_title=\(title)", "engine_name=\(name)", "engine=\(engine ? "ok" : "missing")",
                     "patched=\(engine ? "ok" : "missing")", "patches=\(patches.rawValue)"]
        lines += unpatched.map { "unpatched_file=\($0)" }
        lines += ["game=\(game ? "ok" : "missing")", "ready=\(engine && game ? "yes" : "no")",
                  "wineserver=\(server ? "running" : "stopped")"]
        return lines.joined(separator: "\n")
    }
}

package enum Action: Sendable {
    case engine, game(URL), configure, patches, sync, uninstall, collectLogs
    case copyScripts([URL]), retina(String), clearShaders
}

package struct Installer: Sendable {
    let engine: EngineDescriptor
    let report: Reporter

    package init(send: @escaping @Sendable (InstallEvent) -> Void = { _ in }) throws {
        engine = try EngineDescriptor.load()
        report = Reporter(send: send)
    }

    package func verifyResources() throws {
        if Paths.checkout { try Prebuilt.verify() }
        else { try engine.verifyPrebuilt() }
    }

    package var gameVersion: String? { Registry().version }

    package func launcherPath() throws -> URL {
        guard let exe = Registry().launcher else { throw Failure("The launcher installation is missing.") }
        return exe
    }

    package var wineRunning: Bool { (try? Wine.processes().isEmpty) == false }

    package func status() -> EngineStatus {
        let reg = Registry()
        let game = Paths.ready.regularFileTarget != nil && reg.launcher != nil
        let bad = engine.unpatched()
        let issue = engine.installIssue?.relative(to: Paths.resources)
        let usable = issue == nil && Wine.intelPrefix()
        let installed = usable && bad.isEmpty
        var changes = bad + AppBundles.missing + reg.missing
        if let issue, !bad.contains(issue) { changes.append(issue) }
        if game { changes += ResourceSync.drift() }
        let patches: EngineStatus.Patches
        if !usable { patches = .engine }
        else { patches = changes.isEmpty ? .ok : .update }
        return EngineStatus(title: engine.title, name: engine.name, engine: installed, game: game,
                            server: Wine.serverRunning(), patches: patches, unpatched: changes)
    }

    private func locked<T>(_ operation: () throws -> T) throws -> T {
        try Files.locked(URL(filePath: Paths.support.path + ".lock"),
                         "The bottle is busy or cannot be locked. Try again when the other operation finishes.") {
            try Paths.logs.makeDirectory()
            do { return try operation() }
            catch {
                report.log("ERROR: \(error.localizedDescription)")
                throw error
            }
        }
    }

    var adapter: CrossOverAdapter { CrossOverAdapter(engine: engine, layout: Paths.layout) }

    package func launch() throws -> Never {
        try locked {
            let command = try adapter.command(for: .launcher(executable: launcherPath()))
            try LauncherData.link()
            try command.execute()
        }
    }

    package func perform(_ action: Action) throws {
        if case .collectLogs = action {
            report.send(.done(try collectLogs().path))
            return
        }
        if Paths.checkout {
            switch action {
            case .engine, .game, .configure, .patches, .sync:
                return try Prebuilt.locked {
                    try Prebuilt.verify()
                    try run(action)
                }
            default: break
            }
        }
        try run(action)
    }

    private func run(_ action: Action) throws {
        try locked {
            report.log("Obsidian Games \(Paths.version): \(action)")
            try AppBundles.checkDestinations(for: action)
            switch action {
            case .engine: try installEngine()
            case .game(let file): try installGame(from: file)
            case .patches: try patch()
            case .sync:
                report.send(.phase("Closing Wine"))
                try Wine.stop()
                try patch()
                let verified = status()
                guard verified.ready else {
                    let names = verified.unpatched.prefix(4).joined(separator: ", ")
                    throw Failure("Still out of sync: \(names). See \(Paths.log.path).")
                }
            case .configure:
                try Wine.requireStopped()
                guard Paths.prefix.appending(path: "user.reg").exists else { throw Failure("Install the Wine engine first.") }
                try Settings.writeDefaults()
                try configure()
            case .uninstall: try uninstall()
            case .copyScripts(let files): try ResourceSync.copyScripts(files)
            case .retina(let scale): try setRetina(scale)
            case .clearShaders:
                report.send(.phase("Clearing shader caches"))
                try ShaderCache.clear(report)
            case .collectLogs: break
            }
        }
        if case .retina = action { try launch() }
        report.send(.done(""))
    }

    private func patch() throws {
        report.send(.phase("Updating the engine"))
        report.step("Checking this Mac")
        try Wine.checkHost(mebibytes: 256)
        try Wine.recoverBottle()
        report.step("Checking the app's prebuilt files")
        try engine.verifyPrebuilt()
        guard engine.installIssue == nil, Wine.intelPrefix() else {
            throw Failure("The engine is missing or its original files do not match. Choose Install Engine.")
        }
        report.step("Patching the Wine engine")
        try updateFiles()
        try configure()
        report.step("Checking the engine and prefix")
        try verifyEngine()
        try Files.write(Paths.version + "\n", to: Paths.bottle.appending(path: ".stale"))
        if Paths.ready.regularFile { try Files.write(Paths.version + "\n", to: Paths.ready) }
    }

    func configure() throws {
        report.step("Making the game's apps")
        try AppBundles.install()
        try ResourceSync.apply()
        report.step("Configuring the bottle")
        try Registry().configure()
        let missing = Registry().missing
        guard missing.isEmpty else { throw Failure("Settings did not take: \(missing.joined(separator: ", ")).") }
    }

    private func setRetina(_ scale: String) throws {
        guard scale.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil, let value = Double(scale),
              value > 0, let dpi = UInt32(exactly: (96 * value).rounded()) else {
            throw Failure("Expected a positive Retina scale.")
        }
        defer { Wine.flush() }
        let driver = #"Software\Wine\Mac Driver"#
        try Registry.set(driver, "RetinaMode", "y", label: "Retina mode")
        try Registry.set(driver, "RetinaScale", scale, label: "Retina scale")
        try Registry.set(#"Control Panel\Desktop"#, "LogPixels", String(dpi), type: "REG_DWORD", label: "DPI")
        print("RetinaScale=\(scale)  LogPixels=\(dpi)")
        fflush(nil)
    }

    private func uninstall() throws {
        report.send(.phase("Removing"))
        let bottle = Paths.bottle
        // A missing bottle still leaves settings behind to remove.
        if bottle.exists {
            try Wine.requireStopped()
            try LauncherData.preserveBeforeRemoval()
            report.step("Removing the engine, prefix and game files")
            try Files.fm.removeItem(at: bottle)
        }
        try removeLegacyConfig()
        try Files.removeFile(Paths.ready)
        try Files.removeFile(Paths.config)
        rmdir(Paths.support.path)
    }
}
