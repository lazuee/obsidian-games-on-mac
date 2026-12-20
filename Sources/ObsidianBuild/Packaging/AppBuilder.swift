import Foundation
import ObsidianCore

/// Compiles the package's executables with SwiftPM and assembles the app
/// bundle, then checks the result before it replaces the build or the install.
struct AppBuilder {
    static let name = BundleInfo.appName
    private static let executables = ["ObsidianGames", HelperRole.cli.rawValue]

    let output: URL
    let build: Build
    private var tools = Tools()

    // actool ships only with Xcode, not with the Command Line Tools.
    init(output: URL, from build: Build) {
        self.output = output
        self.build = build
        tools.selectXcode()
    }

    static func app(in output: URL) -> URL { output.appending(path: "\(name).app") }

    func build(install: Bool) throws {
        let app = Self.app(in: output)
        try Files.locked(URL(filePath: app.path + ".lock"), "Another app build is running.") {
            try Prebuilt.locked(build.prebuilt) { try Prebuilt.verify(build.prebuilt, patches: build.patches) }
            let bin = try compile()
            try replace(app) { try assemble($0, from: bin) }
            if install {
                let target = build.installedApp
                guard target.standardizedFileURL != app.standardizedFileURL else { throw Failure("Duplicate build and install paths.") }
                try replace(target, cloning: app) { _ in }
                print("==> installed to \(target.path)")
            } else { print("==> done: \(app.path)") }
        }
    }

    /// A scratch path of its own keeps the release build apart from the
    /// debug build that `swift run ogbuild` itself is running from.
    private func compile() throws -> URL {
        print("==> building the app with SwiftPM")
        try output.makeDirectory()
        let options = ["build", "--configuration", "release", "--arch", "arm64",
                       "--package-path", build.source.path, "--scratch-path", output.appending(path: "swiftpm").path]
        for product in Self.executables + [BundleInfo.helperExecutable] {
            try tools.run("/usr/bin/xcrun", ["swift"] + options + ["--product", product],
                          log: output.appending(path: "swift-build.log"))
        }
        return URL(filePath: try tools.output("/usr/bin/xcrun", ["swift"] + options + ["--show-bin-path"]))
    }

    private func assemble(_ app: URL, from bin: URL) throws {
        print("==> assembling \(app.lastPathComponent)")
        let contents = app.appending(path: "Contents")
        let macOS = contents.appending(path: "MacOS"), resources = contents.appending(path: "Resources")
        for tool in Self.executables {
            try Files.copy(bin.appending(path: tool), to: macOS.appending(path: tool), mode: 0o755)
        }
        // ditto keeps the framework's symlinks and Sparkle's own signatures,
        // which the bundle's seal then covers.
        let frameworks = contents.appending(path: "Frameworks")
        try frameworks.makeDirectory()
        try tools.run("/usr/bin/ditto", [bin.appending(path: "Sparkle.framework").path,
                                         frameworks.appending(path: "Sparkle.framework").path])
        try Self.plist(for: build).write(to: contents.appending(path: "Info.plist"))
        try Files.write("APPL????", to: contents.appending(path: "PkgInfo"))
        let helper = BundleInfo.helper(in: app).appending(path: "Contents")
        try Files.copy(bin.appending(path: BundleInfo.helperExecutable),
                       to: helper.appending(path: "MacOS/\(BundleInfo.helperExecutable)"), mode: 0o755)
        try Self.helperPlist(for: build).write(to: helper.appending(path: "Info.plist"))
        try Files.write("APPL????", to: helper.appending(path: "PkgInfo"))
        // The app's own icon sits in Resources; the generated game and
        // AlphaGuard apps take theirs from a folder named for the icon.
        try compileIcon("obsidian-games", into: resources)
        for icon in ["ros", "agc"] { try compileIcon(icon, into: resources.appending(path: icon)) }
        try Prebuilt.locked(build.prebuilt) {
            try Prebuilt.verify(build.prebuilt, patches: build.patches)
            try copyPrebuilt(into: resources.appending(path: "prebuilt"))
        }
        // The winemac updater in v1.0.0 and v1.0.1 (the old patch 028) runs this path with /bin/bash.
        try Files.copy(build.source.appending(path: "scripts/bundle-command.sh"),
                       to: resources.appending(path: "scripts/build.sh"), mode: 0o755)
        // Extended attributes such as Finder info make codesign refuse the bundle.
        try tools.run("/usr/bin/xattr", ["-cr", app.path])
        try sign(app)
    }

    private func compileIcon(_ name: String, into folder: URL) throws {
        try folder.makeDirectory()
        let source = build.source.appending(path: "Sources/ObsidianGames/Resources/\(name).icon")
        try tools.run("/usr/bin/xcrun", [
            "actool", source.path, "--compile", folder.path, "--platform", "macosx",
            "--minimum-deployment-target", BundleInfo.minimumSystem, "--app-icon", name,
            "--output-partial-info-plist", output.appending(path: "\(name)-icon.plist").path,
        ], log: output.appending(path: "actool.log"))
        for file in ["Assets.car", "\(name).icns"] where !folder.appending(path: file).regularFile {
            throw Failure("actool did not produce \(file) for \(name).")
        }
    }

    /// Only published components: a staged or backed-up copy, or a folder
    /// without VERSION, is not part of the engine.
    private func copyPrebuilt(into target: URL) throws {
        for engine in EngineCatalog.known {
            let root = build.prebuilt(for: engine), dest = target.appending(path: engine.folder)
            try dest.makeDirectory()
            let names = (try? Files.fm.contentsOfDirectory(atPath: root.path)) ?? []
            for name in names.sorted() {
                let folder = root.appending(path: name)
                guard !name.contains(".stage."), !name.hasSuffix(".og-previous"), folder.isDirectory,
                      folder.appending(path: "VERSION").regularFile else { continue }
                try tools.run("/usr/bin/ditto", [folder.path, dest.appending(path: name).path])
            }
        }
        try tools.run("/usr/bin/find", [target.path, "-name", ".DS_Store", "-delete"])
    }

    /// Ad hoc unless OG_SIGN_IDENTITY names a certificate in the keychain.
    /// Inside out: the bundle's seal covers the already signed helper.
    private func sign(_ app: URL) throws {
        let identity = Paths.value("OG_SIGN_IDENTITY") ?? "-"
        for target in [HelperRole.cli.executable(in: app), BundleInfo.helper(in: app), app] {
            try tools.run("/usr/bin/codesign", ["--force", "--sign", identity, "--timestamp=none", target.path])
        }
    }

    /// The app's Info.plist. BundleInfo also feeds the bundles the app
    /// generates, so they cannot disagree.
    static func plist(for build: Build) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: info(build), format: .xml, options: 0)
    }

    private static func info(_ build: Build) -> [String: Any] {
        [
            "CFBundleExecutable": "ObsidianGames", "CFBundleIdentifier": BundleInfo.installerID,
            "CFBundleName": name, "CFBundleDisplayName": name, "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0", "CFBundleDevelopmentRegion": "en",
            "CFBundleShortVersionString": build.version, "CFBundleVersion": build.buildNumber,
            "CFBundleSupportedPlatforms": ["MacOSX"],
            "CFBundleIconFile": "obsidian-games", "CFBundleIconName": "obsidian-games",
            "LSArchitecturePriority": ["arm64"], "LSMinimumSystemVersion": BundleInfo.minimumSystem,
            "LSApplicationCategoryType": "public.app-category.utilities",
            "NSHighResolutionCapable": true, "NSDownloadsFolderUsageDescription": BundleInfo.downloadsUsage,
            "NSDesktopFolderUsageDescription": BundleInfo.desktopUsage,
            "NSMicrophoneUsageDescription": BundleInfo.microphoneUsage,
            "NSHumanReadableCopyright": BundleInfo.copyright,
            // Only the launcher's Check for Updates… (patch 028) starts Sparkle.
            "SUFeedURL": BundleInfo.feedURL, "SUPublicEDKey": BundleInfo.updateKey,
            "SUEnableAutomaticChecks": false, "SUVerifyUpdateBeforeExtraction": true,
        ]
    }

    /// Sparkle reads the feed, key and version from the outer app, the host bundle it updates.
    static func helperPlist(for build: Build) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleExecutable": BundleInfo.helperExecutable, "CFBundleIdentifier": BundleInfo.helperID,
            "CFBundleName": "\(name) Helper", "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0", "CFBundleDevelopmentRegion": "en",
            "CFBundleShortVersionString": build.version, "CFBundleVersion": build.buildNumber,
            "LSArchitecturePriority": ["arm64"], "LSMinimumSystemVersion": BundleInfo.minimumSystem,
            "NSHighResolutionCapable": true, "LSUIElement": true,
        ] as [String: Any], format: .xml, options: 0)
    }

    /// The Info.plist of an app this tool built, nil for any other app.
    static func info(of app: URL) -> NSDictionary? {
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        return info?["CFBundleIdentifier"] as? String == BundleInfo.installerID ? info : nil
    }

    private func replace(_ destination: URL, cloning source: URL? = nil, populate: (URL) throws -> Void) throws {
        try Files.stage(destination, cloning: source) { stage in
            if destination.exists, Self.info(of: destination) == nil {
                throw Failure("Cannot replace an unrecognized app at \(destination.path).")
            }
            try populate(stage)
            try tools.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", stage.path])
            let bin = stage.appending(path: "Contents/MacOS")
            let helper = BundleInfo.helper(in: stage).appending(path: "Contents/MacOS/\(BundleInfo.helperExecutable)")
            for tool in Self.executables.map({ bin.appending(path: $0) }) + [helper] {
                guard try tools.output("/usr/bin/lipo", ["-archs", tool.path]) == "arm64" else {
                    throw Failure("Unexpected architecture for \(tool.lastPathComponent).")
                }
            }
            try tools.run(HelperRole.cli.executable(in: stage).path, ["verify-resources"])
        }
    }
}
