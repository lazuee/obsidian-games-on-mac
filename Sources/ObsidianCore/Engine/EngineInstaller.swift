import Foundation

extension EngineDescriptor {
    package func unpack(_ archive: URL, into stage: URL, log: URL? = nil, beforePatch: () -> Void = {}) throws {
        try ProcessRunner.run("/usr/bin/tar", ["-xJf", archive.path, "-C", stage.path,
                                              "--strip-components", "1", "wine"], log: log)
        for name in ["include", "lib/wine/tests", "share/man"] {
            let dir = stage.appending(path: name)
            if dir.exists { try Files.fm.removeItem(at: dir) }
        }
        beforePatch()
        try patchStagedEngine(stage)
    }
}

extension Installer {
    func installEngine() throws {
        report.send(.phase("Engine"))
        report.step("Checking this Mac")
        try Wine.checkHost(mebibytes: 3072)
        try Wine.recoverBottle()
        try engine.verifyPrebuilt()
        if engine.installIssue == nil {
            try updateFiles()
        } else {
            try checkEngineDestination()
            let archive = try Downloader(engine: engine, report: report).fetch()
            report.step("Unpacking \(engine.title)")
            try Files.stage(Paths.engine) { stage in
                try engine.unpack(archive, into: stage, log: Paths.log) {
                    report.step("Installing patched Wine files and mtld3d \(engine.renderer)")
                }
                try checkEngineDestination()
            }
            try restoreStubs()
            try removeLegacyConfig()
        }

        try AppBundles.writeBottle()
        if Paths.prefix.appending(path: "drive_c").isDirectory {
            // Never stage or replace an existing prefix containing the user's game.
            report.step("Updating the Wine prefix")
            try boot(Paths.prefix, existing: true)
        } else {
            report.step("Creating the Wine prefix (a minute)")
            // Only an empty placeholder may be removed. If another process
            // creates a prefix during wineboot, exclusive publication must fail.
            guard rmdir(Paths.prefix.path) == 0 || errno == ENOENT else {
                throw Failure("Cannot replace the existing prefix at \(Paths.prefix.path).")
            }
            try Files.publishNewDirectory(Paths.prefix) { stage in
                try boot(stage, existing: false)
                guard Wine.intelPrefix(stage) else { throw Failure("Wine did not create an x86_64 prefix.") }
            }
        }
        try Settings.writeDefaults()
        try Files.write(engine.marker + "\n", to: Paths.layout.stamp)
        report.step("Checking the Wine engine and prefix")
        try verifyEngine()
        if Paths.gameApp.isDirectory || Paths.ready.exists {
            try configure()
        }
    }

    private func checkEngineDestination() throws {
        let root = Paths.engine
        if Paths.prefix.isDirectory { try Files.requireOutside(root, of: Paths.prefix) }
        try Paths.checkReplacement(of: root)
        guard root.exists else { return }
        // A failed first boot can leave an unpacked engine without its stamp.
        let known = Paths.layout.stamp.regularFile || (Paths.layout.libraries.isDirectory && Paths.wine.executable)
        guard !root.isLink, try known || Files.fm.contentsOfDirectory(atPath: root.path).isEmpty else {
            throw Failure("Cannot replace an unrecognized engine at \(root.path).")
        }
    }

    private func boot(_ prefix: URL, existing: Bool) throws {
        defer { Wine.flush(prefix) }
        guard try Wine.run(["wineboot", existing ? "-u" : "--init"], prefix: prefix,
                           extra: existing ? [:] : ["WINEARCH": "win64"]) else {
            throw Failure("Could not prepare the Wine prefix. See \(Paths.log.path).")
        }
    }

    func updateFiles() throws {
        guard !engine.unpatched().isEmpty else { return }
        try checkEngineDestination()
        try Files.stage(Paths.engine, cloning: Paths.engine) { stage in
            try engine.patchStagedEngine(stage)
        }
    }

    func verifyEngine() throws {
        guard engine.installIssue == nil, Wine.intelPrefix(), engine.unpatched().isEmpty else {
            throw Failure("Wine or its prefix did not pass verification. See \(Paths.log.path).")
        }
    }

    // Older releases installed these overrides directly into the prefix.
    // Keep anything that cannot be identified as one of those exact files.
    private func restoreStubs() throws {
        for (name, hashes) in engine.legacy {
            let file = Paths.prefix.appending(path: "drive_c/windows/system32/\(name)")
            guard file.regularFile else { continue }
            let source = Paths.engine.appending(path: "lib/wine/x86_64-windows/\(name)")
            if hashes.contains(try Files.sha256(file)) { try Files.copy(source, to: file) }
            let backup = file.appendingPathExtension("stock")
            if name == "d3d9.dll", backup.regularFile,
               Files.fm.contentsEqual(atPath: source.path, andPath: file.path),
               Files.fm.contentsEqual(atPath: source.path, andPath: backup.path) {
                try Files.removeFile(backup)
            }
        }
    }

    func removeLegacyConfig() throws {
        let file = Paths.support.appending(path: "dxvk.conf")
        if file.regularFile, try Files.sha256(file) == engine.legacyConfig { try Files.removeFile(file) }
    }
}
