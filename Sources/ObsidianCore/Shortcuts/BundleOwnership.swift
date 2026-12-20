import Foundation

extension AppBundles {
    /// The bundles an action writes or removes, which must be this app's.
    enum Ownership { case nothing, bottle, everything, removal }

    // Wine looks up the loaders by fixed names, so unlike a general-purpose
    // shortcut manager we can't choose a different filename on collision.
    static func check(_ ownership: Ownership, in locations: Locations, build: Build) throws {
        let bottle = bottle(in: locations, build: build), apps = apps(in: locations, build: build)
        switch ownership {
        case .nothing: break
        case .bottle: try bottle.checkOwner()
        case .everything:
            try bottle.checkOwner()
            for app in apps { try app.checkOwner() }
        case .removal:
            try bottle.checkOwner(removing: true)
            // Removing the bottle also removes its nested helper apps, but
            // never touches a destination configured outside the bottle.
            let prefix = bottle.path.standardizedFileURL.path + "/"
            for app in apps where app.path.standardizedFileURL.path.hasPrefix(prefix) {
                try app.checkOwner(removing: true)
            }
        }
    }

    func checkOwner(removing: Bool = false) throws {
        let conflict = Failure("Cannot \(removing ? "remove" : "update") an unrecognized app at \(path.path).")
        guard !path.isLink else { throw conflict }
        guard path.exists else { return }
        guard path.isDirectory else { throw conflict }
        let contents = path.appending(path: "Contents")
        let plist = contents.appending(path: "Info.plist")
        guard !contents.isLink, !plist.isLink, !contents.appending(path: "MacOS").isLink else { throw conflict }
        let info = NSDictionary(contentsOf: plist)
        if let owner = info?["CFBundleIdentifier"] as? String {
            guard owner == id else { throw conflict }
            return
        }
        // Before setup, configure.sh could create just the helper's icon
        // and name. Don't infer ownership from these keys on a real app.
        if loader != nil, let info, info["CFBundleIdentifier"] == nil, info["CFBundleExecutable"] == nil,
           info["CFBundleName"] as? String == name, info["CFBundleIconName"] as? String == icon,
           info["CFBundleIconFile"] as? String == icon, plist.regularFile,
           try Files.fm.contentsOfDirectory(atPath: path.path) == ["Contents"],
           try Files.fm.contentsOfDirectory(atPath: contents.path) == ["Info.plist"] { return }

        // An interrupted setup can leave the app without its plist. Only
        // repair a recognizable layout; never remove it based on layout alone.
        guard !removing else { throw conflict }
        if try Files.fm.contentsOfDirectory(atPath: path.path).isEmpty { return }
        let helper = helperRole.executable(in: path)
        if let loader {
            let entry = contents.appending(path: "MacOS/\(loader)")
            guard entry.executable, helper.regularFile, helper.executable else { throw conflict }
            let linked = contents.appending(path: "MacOS/ntdll.so").isLink &&
                contents.appending(path: "Resources/prefix").isLink
            guard linked || Self.linksToHelper(entry) else { throw conflict }
        } else {
            // Staging the very first engine creates Contents/Resources
            // before wineboot or the bottle helper exists.
            let scaffold = !plist.exists && !contents.appending(path: "MacOS").exists &&
                contents.appending(path: "Resources").isDirectory
            guard scaffold || helper.executable ||
                  contents.appending(path: "Resources/wine/bin/wine").executable else { throw conflict }
        }
    }
}
