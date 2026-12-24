import Foundation

extension Installer {
    func installEngine() throws {
        report.send(.phase("Engine"))
        report.step("Checking this Mac")
        try wine.checkHost(mebibytes: 3072)
        try wine.recoverBottle()
        try engine.verifyPrebuilt()
        if engine.issue == nil {
            try updateFiles()
        } else {
            try checkEngineDestination()
            let archive = try Downloader(engine: engine.descriptor, folder: locations.downloads, report: report).fetch()
            report.step("Unpacking \(engine.descriptor.title)")
            try Files.stage(engine.layout.root) { stage in
                try engine.at(stage).unpack(archive, log: locations.log) {
                    report.step("Installing patched Wine files and mtld3d \(engine.descriptor.renderer)")
                }
                try checkEngineDestination()
            }
            try removeLegacyFiles()
        }

        try AppBundles.writeBottle(in: locations, build: build)
        let shared = SharedData(locations: locations)
        if locations.prefix.appending(path: "drive_c").isDirectory {
            // Never stage or replace an existing prefix. It can still hold the user's game.
            report.step("Updating the Wine prefix")
            // Clears links to a damaged registry before Wine loads it. linkGame reports a failure.
            try? shared.registry.link()
            try boot(locations.prefix, existing: true)
        } else {
            report.step("Creating the Wine prefix (a minute)")
            // Only an empty placeholder may be removed. If another process
            // creates a prefix during wineboot, exclusive publication must fail.
            guard rmdir(locations.prefix.path) == 0 || errno == ENOENT else {
                throw Failure("Cannot replace the existing prefix at \(locations.prefix.path).")
            }
            try Files.publishNewDirectory(locations.prefix) { stage in
                // wineboot adds what this engine needs to a kept registry.
                try? shared.registry(in: stage).link()
                try boot(stage, existing: false)
                guard Prefix.isIntel(stage) else { throw Failure("Wine did not create an x86_64 prefix.") }
            }
        }
        // A game kept from an earlier bottle is back before configure() looks for it.
        shared.linkGame(explain: report.warn)
        try Settings.writeDefaults(locations)
        try engine.writeStamp()
        report.step("Checking the Wine engine and prefix")
        try verifyEngine()
        if locations.gameApp.isDirectory || locations.ready.exists {
            try configure()
        }
    }

    /// Refuses to replace an engine folder this app can't recognize as one it unpacked.
    func checkEngineDestination() throws {
        let layout = engine.layout, root = layout.root
        if locations.prefix.isDirectory { try Files.requireOutside(root, of: locations.prefix) }
        try locations.checkReplacement(of: root)
        guard root.exists else { return }
        // A failed first boot can leave an unpacked engine without its stamp.
        let known = layout.stamp.regularFile || (layout.libraries.isDirectory && layout.wine.executable)
        guard !root.isLink, try known || Files.fm.contentsOfDirectory(atPath: root.path).isEmpty else {
            throw Failure("Cannot replace an unrecognized engine at \(root.path).")
        }
    }

    private func boot(_ prefix: URL, existing: Bool) throws {
        defer { wine.flush(prefix) }
        guard try wine.run(.boot(prefix: prefix, fresh: !existing)) else {
            throw Failure("Could not prepare the Wine prefix. See \(locations.log.path).")
        }
    }

    func updateFiles() throws {
        guard !engine.unpatched().isEmpty else { return }
        try checkEngineDestination()
        try Files.stage(engine.layout.root, cloning: engine.layout.root) { stage in
            try engine.at(stage).patch()
        }
    }

    func verifyEngine() throws {
        guard engine.issue == nil, Prefix.isUsable(locations.prefix), engine.unpatched().isEmpty else {
            throw Failure("Wine or its prefix did not pass verification. See \(locations.log.path).")
        }
    }

    /// Undoes what older releases left in the bottle. Only files identified by
    /// hash as exactly what they shipped are changed; anything else is the user's.
    func removeLegacyFiles() throws {
        try restoreStubs()
        let config = locations.support.appending(path: "dxvk.conf")
        if config.regularFile, try Files.sha256(config) == engine.descriptor.legacyConfig { try Files.removeFile(config) }
    }

    // Older releases installed these overrides directly into the prefix.
    private func restoreStubs() throws {
        for (name, hashes) in engine.descriptor.legacy {
            let file = locations.prefix.appending(path: "drive_c/windows/system32/\(name)")
            guard file.regularFile else { continue }
            let source = engine.layout.libraries.appending(path: "x86_64-windows/\(name)")
            if hashes.contains(try Files.sha256(file)) { try Files.copy(source, to: file) }
            let backup = file.appendingPathExtension("stock")
            if name == "d3d9.dll", backup.regularFile,
               Files.fm.contentsEqual(atPath: source.path, andPath: file.path),
               Files.fm.contentsEqual(atPath: source.path, andPath: backup.path) {
                try Files.removeFile(backup)
            }
        }
    }
}
