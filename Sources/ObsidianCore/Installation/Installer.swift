import Foundation

package enum Action: Equatable, Sendable {
    case engine, game(URL), configure, patches, sync, uninstall
    /// Removes what the user chose. Uninstall is the game and the settings.
    case clearData(Set<DataItem>)
    /// Zips the logs to the Desktop. Its done event carries the zip's path,
    /// for the caller to show.
    case collectLogs
    case copyScripts([URL]), clearShaders
}

package struct Installer: Sendable {
    let locations: Locations
    let build: Build
    let engine: Engine
    let report: Reporter
    let wine: any Wine

    package init(_ locations: Locations, _ build: Build,
                 send: @escaping @Sendable (InstallEvent) -> Void = { _ in }) throws {
        try self.init(locations, build, wine: nil, send: send)
    }

    /// `wine` stands in for the engine's Wine, which starts real processes.
    init(_ locations: Locations, _ build: Build, wine: (any Wine)?,
         send: @escaping @Sendable (InstallEvent) -> Void = { _ in }) throws {
        let descriptor = build.engine(for: locations)
        self.locations = locations.using(descriptor)
        self.build = build
        engine = Engine(descriptor, root: self.locations.engine(for: descriptor).root,
                        prebuilt: build.prebuilt(for: descriptor))
        report = Reporter(send: send, file: self.locations.log)
        self.wine = wine ?? EngineWine(engine: engine, locations: self.locations, build: build)
    }

    package func verifyResources() throws {
        if build.checkout { try Prebuilt.verify(build.prebuilt, patches: build.patches) }
        else { try engine.verifyPrebuilt() }
    }

    package var wineRunning: Bool { (try? wine.processes().isEmpty) == false }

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

    package func launch(from entry: LaunchEntry) throws -> Never {
        try locked {
            let launcher = try LaunchGate.verdict(from: entry, launcher: Registry(locations).launcher,
                                                  engineUsable: engine.issue == nil && Prefix.matches(locations.prefix, engine.descriptor)).get()
            try LauncherData(locations: locations).link()
            try wine.execute(.launcher(executable: launcher))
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
        case .uninstall: try run(action, owning: .removal) { try clear(DataItem.uninstall) }
        case .clearData(let items):
            let owning: AppBundles.Ownership = items.contains(.game) ? .removal : items.contains(.profile) ? .bottle : .nothing
            try run(action, owning: owning) { try clear(items) }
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
        // Clearing settings removes WINE_ENGINE. Show the engine the next action will use.
        if build.engine(for: locations).id != engine.descriptor.id {
            return try Installer(locations, build).status()
        }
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
        try wine.checkHost(mebibytes: 256, rosetta: engine.descriptor.needsRosetta)
        try wine.recoverBottle()
        report.step("Checking the app's prebuilt files")
        try engine.verifyPrebuilt()
        guard engine.issue == nil, Prefix.matches(locations.prefix, engine.descriptor) else {
            throw Failure("The engine is missing or its original files do not match. Choose Install Engine.")
        }
        report.step("Patching the Wine engine")
        try updateFiles()
        try SharedData(locations: locations).link(in: locations.prefix)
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
        let missing = try Registry(locations).apply(via: wine)
        guard missing.isEmpty else { throw Failure("Settings did not take: \(missing.joined(separator: ", ")).") }
    }
}
