import Foundation

package enum Action: Sendable {
    case engine, game(URL), configure, patches, sync, uninstall, collectLogs
    case copyScripts([URL]), clearShaders
}

package struct Installer: Sendable {
    let locations: Locations
    let build: Build
    let engine: Engine
    let report: Reporter

    package init(_ locations: Locations, _ build: Build,
                 send: @escaping @Sendable (InstallEvent) -> Void = { _ in }) throws {
        self.locations = locations
        self.build = build
        engine = Engine(build.engine, root: locations.engine.root, prebuilt: build.prebuilt)
        report = Reporter(send: send, file: locations.log)
    }

    package func verifyResources() throws {
        if build.checkout { try Prebuilt.verify(build.prebuilt, patches: build.patches) }
        else { try engine.verifyPrebuilt() }
    }

    private func launcherPath() throws -> URL {
        guard let exe = Registry(locations).launcher else { throw Failure("The launcher installation is missing.") }
        return exe
    }

    package var wineRunning: Bool { (try? wine.processes().isEmpty) == false }

    package func status() -> EngineStatus {
        let reg = Registry(locations)
        let game = locations.ready.regularFileTarget != nil && reg.launcher != nil
        let facts = StatusFacts(
            game: game,
            engineIssue: engine.issue?.relative(to: locations.resources),
            intelPrefix: Wine.intelPrefix(locations.prefix),
            unpatched: engine.unpatched().map { $0.relative(to: locations.resources) },
            missing: AppBundles.missing(in: locations, build: build) + reg.missing,
            // Drift doesn't count without the game, so don't compare every resource.
            drift: game ? ResourceSync.drift(in: locations, from: build) : [],
            server: wine.serverRunning())
        return EngineStatus(title: engine.descriptor.title, name: engine.descriptor.name, facts: facts)
    }

    private func locked<T>(_ operation: () throws -> T) throws -> T {
        try Files.locked(URL(filePath: locations.support.path + ".lock"),
                         "The bottle is busy or cannot be locked. Try again when the other operation finishes.") {
            try locations.logs.makeDirectory()
            do { return try operation() }
            catch {
                report.log("ERROR: \(error.localizedDescription)")
                throw error
            }
        }
    }

    var adapter: CrossOverAdapter { CrossOverAdapter(engine: engine, locations: locations, build: build) }
    var wine: Wine { Wine(locations: locations, build: build) }

    package func launch() throws -> Never {
        try locked {
            let command = try adapter.command(for: .launcher(executable: launcherPath()))
            try LauncherData(locations: locations).link()
            try command.execute()
        }
    }

    /// Runs one action and returns the status it leaves the bottle in.
    @discardableResult
    package func perform(_ action: Action) throws -> EngineStatus {
        switch action {
        case .engine: try install(action) { try installEngine() }
        case .game(let file): try install(action) { try installGame(from: file) }
        case .patches: try install(action) { try patch() }
        case .sync:
            try install(action) {
                report.send(.phase("Closing Wine"))
                try wine.stop()
                try patch()
                let verified = status()
                guard verified.ready else {
                    let names = verified.unpatched.prefix(4).joined(separator: ", ")
                    throw Failure("Still out of sync: \(names). See \(locations.log.path).")
                }
            }
        case .configure:
            try install(action) {
                try wine.requireStopped()
                guard locations.prefix.appending(path: "user.reg").exists else {
                    throw Failure("Install the Wine engine first.")
                }
                try Settings.writeDefaults(locations)
                try configure()
            }
        case .uninstall: try run(action, owning: .removal) { try uninstall() }
        case .copyScripts(let files):
            try run(action, owning: .bottle) { try ResourceSync.copyScripts(files, in: locations) }
        case .clearShaders:
            try run(action, owning: .nothing) {
                report.send(.phase("Clearing shader caches"))
                try ShaderCache.clear(in: locations, wine: wine, report: report)
            }
        // Logs matter most while another operation is stuck holding the bottle.
        case .collectLogs:
            report.send(.done(try collectLogs().path))
            return status()
        }
        report.send(.done(""))
        return status()
    }

    /// Installs and repairs write the engine, prefix and apps. A checkout's
    /// prebuilt files can change under it, so they're checked under its lock.
    private func install(_ action: Action, _ body: () throws -> Void) throws {
        guard build.checkout else { return try run(action, owning: .everything, body) }
        try Prebuilt.locked(build.prebuilt) {
            try Prebuilt.verify(build.prebuilt, patches: build.patches)
            try run(action, owning: .everything, body)
        }
    }

    private func run(_ action: Action, owning bundles: AppBundles.Ownership, _ body: () throws -> Void) throws {
        try locked {
            report.log("Obsidian Games \(build.version): \(action)")
            try AppBundles.check(bundles, in: locations, build: build)
            try body()
        }
    }

    private func patch() throws {
        report.send(.phase("Updating the engine"))
        report.step("Checking this Mac")
        try wine.checkHost(mebibytes: 256)
        try wine.recoverBottle()
        report.step("Checking the app's prebuilt files")
        try engine.verifyPrebuilt()
        guard engine.issue == nil, Wine.intelPrefix(locations.prefix) else {
            throw Failure("The engine is missing or its original files do not match. Choose Install Engine.")
        }
        report.step("Patching the Wine engine")
        try updateFiles()
        try configure()
        report.step("Checking the engine and prefix")
        try verifyEngine()
        try Files.write(build.version + "\n", to: locations.bottle.appending(path: ".stale"))
        if locations.ready.regularFile { try Files.write(build.version + "\n", to: locations.ready) }
    }

    func configure() throws {
        report.step("Making the game's apps")
        try AppBundles.install(in: locations, build: build)
        try ResourceSync.apply(in: locations, from: build)
        report.step("Configuring the bottle")
        try Registry(locations).configure(with: wine)
        let missing = Registry(locations).missing
        guard missing.isEmpty else { throw Failure("Settings did not take: \(missing.joined(separator: ", ")).") }
    }

    private func uninstall() throws {
        report.send(.phase("Removing"))
        let bottle = locations.bottle
        // A missing bottle still leaves settings behind to remove.
        if bottle.exists {
            try wine.requireStopped()
            try LauncherData(locations: locations).preserveBeforeRemoval()
            report.step("Removing the engine, prefix and game files")
            try Files.fm.removeItem(at: bottle)
        }
        try removeLegacyConfig()
        try Files.removeFile(locations.ready)
        try Files.removeFile(locations.config)
        rmdir(locations.support.path)
    }
}
