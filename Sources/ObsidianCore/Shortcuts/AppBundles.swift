import Foundation
import Security

struct AppBundles {
    static func bottle(in locations: Locations, build: Build) -> AppBundles {
        AppBundles(locations: locations, build: build, path: locations.bottle, id: BundleInfo.bottleID,
                   name: BundleInfo.appName, icon: "obsidian-games", loader: nil)
    }

    /// The game, AlphaGuard and the launcher, which Wine starts by their loader
    /// names. Only an engine with patch 002 starts them that way.
    static func apps(in locations: Locations, build: Build) -> [AppBundles] {
        guard build.engine(for: locations).appLoaders else { return [] }
        return [AppBundles(locations: locations, build: build, path: locations.gameApp, id: BundleInfo.gameID,
                    name: BundleInfo.gameName, icon: "ros", loader: "ros64.exe", extra: [
                        "LSApplicationCategoryType": "public.app-category.action-games",
                        "LSSupportsGameMode": true,
                        "NSMicrophoneUsageDescription": BundleInfo.microphoneUsage,
                    ]),
         AppBundles(locations: locations, build: build, path: locations.guardApp, id: BundleInfo.guardID,
                    name: "AlphaGuard", icon: "agc", loader: "agc.exe"),
         AppBundles(locations: locations, build: build, path: locations.launcher, id: BundleInfo.launcherID,
                    name: BundleInfo.appName, icon: "obsidian-games", loader: "obs_launcher.exe")]
    }

    static func ownsLegacyLauncher(in locations: Locations) -> Bool {
        let old = locations.legacyLauncher
        return !old.isLink && old.appending(path: "Contents/MacOS/obs_launcher.exe").executable &&
            NSDictionary(contentsOf: old.appending(path: "Contents/Info.plist"))?["CFBundleIdentifier"] as? String
            == BundleInfo.launcherID
    }

    let locations: Locations
    let build: Build
    let path: URL
    let id, name, icon: String
    let loader: String?
    /// Info.plist keys of this bundle alone, over the shared ones.
    var extra: [String: any Sendable] = [:]

    private var engineLayout: EngineLayout { locations.engine(for: build.engine(for: locations)) }

    // Signing embeds a different signature in every copy of run. Compare
    // the source build ID in the sealed plist and verify the signed bundle.
    private var toolHash: String? { try? Files.sha256(build.tool) }

    private static func signed(_ url: URL) -> Bool {
        var code: SecStaticCode?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    private var metadata: [String: Any] {
        var result: [String: Any] = [
            "CFBundleName": name, "CFBundleDisplayName": name, "CFBundleIdentifier": id,
            "CFBundleExecutable": helperRole.rawValue,
            "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": build.version, "CFBundleVersion": build.buildNumber,
            "CFBundleDevelopmentRegion": "en", "LSMinimumSystemVersion": BundleInfo.minimumSystem,
            "CFBundleIconFile": icon, "CFBundleIconName": icon, "LSArchitecturePriority": ["arm64"],
        ]
        if loader == nil {
            result["LSUIElement"] = true
        } else {
            result["OGHelperSHA256"] = toolHash
            result["NSHighResolutionCapable"] = true
            result["NSHumanReadableCopyright"] = BundleInfo.copyright
            result["LSApplicationCategoryType"] = "public.app-category.utilities"
        }
        for (key, value) in extra { result[key] = value }
        return result
    }

    var helperRole: HelperRole { loader == nil ? .bottle : .shortcut }

    private var assetFolder: URL {
        icon == "obsidian-games" ? build.source : build.source.appending(path: icon)
    }

    private func resources(in app: URL) -> URL {
        loader == nil ? locations.resources : app.appending(path: "Contents/Resources")
    }

    private func drift() -> [String] {
        let plist = path.appending(path: "Contents/Info.plist")
        let label = locations.label(plist)
        guard let have = NSDictionary(contentsOf: plist) as? [String: Any] else { return ["Missing: \(label)"] }
        var wanted = metadata
        // A checkout build and a release need not have byte-identical Swift
        // executables. Compare those copies against the bottle's installed helper.
        let helper = build.checkout ? locations.writer : build.tool
        if build.checkout && loader != nil { wanted["OGHelperSHA256"] = try? Files.sha256(helper) }
        let scoped = ["LSApplicationCategoryType", "LSSupportsGameMode", "NSMicrophoneUsageDescription",
                      "NSDownloadsFolderUsageDescription", "NSDesktopFolderUsageDescription"]
        let keys = Set(wanted.keys).union(scoped)
        let bad = keys.filter { key in
            guard let expected = wanted[key] as? NSObject else { return have[key] != nil }
            guard let value = have[key] as? NSObject else { return true }
            return CFGetTypeID(expected) != CFGetTypeID(value) || !expected.isEqual(value)
        }.sorted()
        var issues = bad.isEmpty ? [] : ["App metadata: \(label) \(bad.joined(separator: ", "))"]
        let macOS = path.appending(path: "Contents/MacOS")
        let tool = helperRole.executable(in: path)
        if loader == nil, !Files.matches(helper, tool, mode: 0o755) {
            issues.append(locations.label(tool))
        }
        if let loader {
            if !tool.executable || (!Files.matches(helper, tool, mode: 0o755) && !Self.signed(path)) {
                issues.append(locations.label(tool))
            }
            var have = stat(), want = stat()
            if stat(macOS.appending(path: loader).path, &have) != 0 || stat(engineLayout.loader.path, &want) != 0 ||
                have.st_ino != want.st_ino || have.st_dev != want.st_dev { issues.append("\(name): Wine loader") }
            for (link, target) in links(at: path) where link.resolvingSymlinksInPath().path != target.resolvingSymlinksInPath().path {
                issues.append(locations.label(link))
            }
        }
        for file in ["Assets.car", "\(icon).icns"] {
            let src = assetFolder.appending(path: file), dest = resources(in: path).appending(path: file)
            if src.exists && !Files.fm.contentsEqual(atPath: src.path, andPath: dest.path) {
                issues.append(locations.label(dest))
            }
        }
        return issues
    }

    static func missing(in locations: Locations, build: Build) -> [String] {
        ([bottle(in: locations, build: build)] + apps(in: locations, build: build)).flatMap { $0.drift() }
    }

    private func links(at app: URL) -> [(URL, URL)] {
        [(app.appending(path: "Contents/Resources/prefix"), locations.prefix),
         (app.appending(path: "Contents/Resources/wine"), engineLayout.root),
         (app.appending(path: "Contents/MacOS/ntdll.so"), engineLayout.loader.parent.appending(path: "ntdll.so"))]
    }

    private func write(to dest: URL) throws {
        let contents = dest.appending(path: "Contents")
        let assets = resources(in: dest)
        try assets.makeDirectory()
        let tool = helperRole.executable(in: dest)
        try Files.copy(build.tool, to: tool, mode: 0o755)
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"), options: .atomic)
        let source = assetFolder.appending(path: "\(icon).icns").exists ? assetFolder : resources(in: path)
        for name in ["Assets.car", "\(icon).icns"] {
            let file = source.appending(path: name)
            if file.exists && file.path != assets.appending(path: name).path {
                try Files.copy(file, to: assets.appending(path: name))
            }
        }
    }

    static func writeBottle(in locations: Locations, build: Build) throws {
        try bottle(in: locations, build: build).write(to: locations.bottle)
        try Files.fm.setAttributes([.modificationDate: Date()], ofItemAtPath: locations.bottle.path)
    }

    // Patch 002 starts each process through a named hard link to this engine's
    // loader. Rebuild signed apps as units rather than editing their icons in place.
    static func install(in locations: Locations, build: Build) throws {
        try writeBottle(in: locations, build: build)
        let wineLoader = locations.engine(for: build.engine(for: locations)).loader
        guard wineLoader.executable else { throw Failure("The Wine loader is missing.") }
        for app in apps(in: locations, build: build) {
            guard let loader = app.loader else { continue }
            try Files.stage(app.path) { stage in
                try app.checkOwner()
                try locations.checkReplacement(of: app.path)
                try app.write(to: stage)
                try Files.write("APPL????", to: stage.appending(path: "Contents/PkgInfo"))
                for (link, target) in app.links(at: stage) {
                    try Files.fm.createSymbolicLink(at: link, withDestinationURL: target)
                }
                let executable = stage.appending(path: "Contents/MacOS/\(loader)")
                guard link(wineLoader.path, executable.path) == 0 else { throw Failure("Could not link \(loader).") }
                // The stock CrossOver loader is unsigned. Signing nested code
                // would change the hard-linked engine and break its pinned hash.
                if signed(wineLoader) {
                    try ProcessRunner.run("/usr/bin/codesign", ["--force", "--sign", "-", stage.path], log: locations.log)
                }
            }
        }
        let old = locations.legacyLauncher
        if ownsLegacyLauncher(in: locations) {
            try locations.checkReplacement(of: old)
            try Files.fm.removeItem(at: old)
        }
    }
}
