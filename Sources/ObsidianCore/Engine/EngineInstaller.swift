import Foundation

extension Installer {
    func installEngine() throws {
        report.send(.phase("Engine"))
        report.step("Checking this Mac")
        try wine.checkHost(mebibytes: 3072, rosetta: engine.descriptor.needsRosetta)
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
                    if let renderer = engine.descriptor.renderer {
                        report.step("Installing patched Wine files and mtld3d \(renderer)")
                    }
                }
                try checkEngineDestination()
            }
            try removeLegacyFiles()
        }

        try AppBundles.writeBottle(in: locations, build: build)
        let shared = SharedData(locations: locations)
        try adoptLegacyPrefix()
        if locations.prefix.appending(path: "drive_c").isDirectory {
            // Never stage or replace an existing prefix containing the user's game.
            report.step("Updating the Wine prefix")
            try shared.link(in: locations.prefix)
            try boot(locations.prefix, existing: true)
        } else {
            report.step("Creating the Wine prefix (a minute)")
            // Only an empty placeholder may be removed. If another process
            // creates a prefix during wineboot, exclusive publication must fail.
            guard rmdir(locations.prefix.path) == 0 || errno == ENOENT else {
                throw Failure("Cannot replace the existing prefix at \(locations.prefix.path).")
            }
            try Files.publishNewDirectory(locations.prefix) { stage in
                // Linked first, so Wine registers this engine in the shared registry.
                try shared.link(in: stage)
                try boot(stage, existing: false)
                guard Prefix.matches(stage, engine.descriptor) else {
                    throw Failure("Wine did not create an \(engine.descriptor.arch.rawValue) prefix.")
                }
            }
        }
        // A registry file data/ didn't have yet is the new prefix's own until now.
        try shared.link(in: locations.prefix)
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

    /// Before each engine had a prefix, `prefix` held whichever engine made it
    /// last. An ARM64 one there becomes the prefix of the ARM64 engine in use,
    /// or of the one this Mac offers.
    func adoptLegacyPrefix() throws {
        let legacy = locations.resources.appending(path: EngineDescriptor.cx26v030.prefixFolder)
        guard !legacy.isLink, let arch = Prefix.arch(legacy), arch != EngineDescriptor.cx26v030.arch,
              let owner = engine.descriptor.arch == arch ? engine.descriptor
                : build.engines.available.first(where: { $0.arch == arch }) else { return }
        let destination = locations.resources.appending(path: owner.prefixFolder)
        guard destination.exists || destination.isLink else { return try Files.fm.moveItem(at: legacy, to: destination) }
        if locations.prefix.path == legacy.path {
            throw Failure("Another engine made the prefix at \(legacy.path). Move it away, then choose Install Engine.")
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
        guard engine.issue == nil, Prefix.matches(locations.prefix, engine.descriptor), engine.unpatched().isEmpty,
              SharedData(locations: locations).unlinked(in: locations.prefix).isEmpty else {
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
