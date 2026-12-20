import Foundation

extension AppBundles {
    private var layout: EngineLayout { locations.engine(for: engine) }

    private func links(at app: URL) -> [(URL, URL)] {
        [(app.appending(path: "Contents/Resources/prefix"), locations.prefix),
         (app.appending(path: "Contents/Resources/wine"), layout.root),
         (app.appending(path: "Contents/MacOS/ntdll.so"), layout.loader.parent.appending(path: "ntdll.so"))]
    }

    static func linksToHelper(_ entry: URL) -> Bool {
        (try? Files.fm.destinationOfSymbolicLink(atPath: entry.path)) == HelperRole.shortcut.rawValue
    }

    func loaderDrift(_ loader: String) -> [String] {
        let entry = path.appending(path: "Contents/MacOS/\(loader)")
        var issues: [String] = []
        switch engine.appLoader {
        case .none: break
        case .copied:
            // A hard link can make macOS resolve ros64.exe's PID to AlphaGuard.app
            // in the Game Overlay. Sync must also replace older, byte-identical links.
            let count = try? entry.resourceValues(forKeys: [.linkCountKey]).linkCount
            if count != 1 || !Files.matches(layout.loader, entry, mode: 0o755) {
                issues.append("\(name): Wine loader")
            }
            for (link, target) in links(at: path) where link.resolvingSymlinksInPath().path != target.resolvingSymlinksInPath().path {
                issues.append(locations.label(link))
            }
        case .handoff:
            if !Self.linksToHelper(entry) { issues.append(locations.label(entry)) }
            if !layout.hasWineAlias(loader) { issues.append(locations.label(layout.wineAlias(loader))) }
        }
        return issues
    }

    func installLoader(_ loader: String, in stage: URL) throws {
        let entry = stage.appending(path: "Contents/MacOS/\(loader)")
        switch engine.appLoader {
        case .none: break
        case .copied:
            for (link, target) in links(at: stage) {
                try Files.fm.createSymbolicLink(at: link, withDestinationURL: target)
            }
            try Files.copy(layout.loader, to: entry, mode: 0o755)
        case .handoff:
            // The app can seal a relative link to its own helper, not to
            // another bundle's loader. Keep both sides named for patch 017.
            try Files.fm.createSymbolicLink(atPath: entry.path, withDestinationPath: helperRole.rawValue)
            let alias = layout.wineAlias(loader)
            if !layout.hasWineAlias(loader) {
                guard !layout.root.isLink, !alias.parent.isLink, layout.wine.physicalPath == layout.loader.physicalPath,
                      !alias.exists, !alias.isLink else { throw Failure("Cannot create the Wine link at \(alias.path).") }
                try Files.fm.createSymbolicLink(atPath: alias.path, withDestinationPath: layout.wine.lastPathComponent)
            }
        }
    }

    // Open Anyway skips sync. Never dispatch a Windows child to an old
    // shortcut (which would start the launcher again) or a replaced helper.
    static func handoffs(in locations: Locations, build: Build, engine: EngineDescriptor) -> [String: String] {
        guard engine.appLoader == .handoff else { return [:] }
        var entries: [String: String] = [:]
        for app in apps(in: locations, build: build, engine: engine) {
            guard let exe = app.loader, (try? app.checkOwner()) != nil, app.drift().isEmpty else { continue }
            entries["WINE_MAC_RUN_" + exe] = app.path.appending(path: "Contents/MacOS/\(exe)").path
        }
        return entries
    }
}

extension EngineLayout {
    fileprivate func wineAlias(_ exe: String) -> URL { wine.parent.appending(path: exe) }

    fileprivate func hasWineAlias(_ exe: String) -> Bool {
        let alias = wineAlias(exe)
        return (try? Files.fm.destinationOfSymbolicLink(atPath: alias.path)) == wine.lastPathComponent &&
            alias.executable && alias.physicalPath == loader.physicalPath
    }
}

/// Use the engine the app was built for, not a choice saved mid-session
/// in Settings for the next launch.
package enum WineHandoff {
    package static func loader(for entry: URL, in locations: Locations, bundle: Bundle, prefix: String?) throws -> URL {
        let exe = entry.lastPathComponent
        let failure = Failure("The Wine app needs to be synced.")
        guard bundle.object(forInfoDictionaryKey: "OGWindowsExecutable") as? String == exe,
              let id = bundle.object(forInfoDictionaryKey: "OGWineEngine") as? String,
              let engine = EngineCatalog.find(id), engine.appLoader == .handoff,
              prefix == locations.using(engine).prefix.path else { throw failure }
        let layout = locations.engine(for: engine)
        guard engine.validLoader(layout.loader), layout.hasWineAlias(exe) else { throw failure }
        return layout.wineAlias(exe)
    }
}
