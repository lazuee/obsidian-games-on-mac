import Foundation

package enum Setup {
    private static let stem = "rosorigin-full-setup"
    /// A zip under this size holds only the launcher, not the full client.
    static let fullZipBytes: Int64 = 9_000_000_000
    private static func isSetup(_ name: String) -> Bool {
        name.lowercased().hasPrefix(stem) && name.lowercased().hasSuffix(".exe")
    }

    package static func findDownload(in locations: Locations) -> URL? {
        let directory = locations.home.appending(path: "Downloads")
        let urls = try? Files.fm.contentsOfDirectory(at: directory.resolvingSymlinksInPath(),
                                                    includingPropertiesForKeys: [.contentModificationDateKey])
        func modified(_ file: URL) -> Date {
            (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return urls?.filter {
            let name = $0.lastPathComponent.lowercased()
            return (isSetup(name) || (name.hasPrefix("ros_origin_") && name.hasSuffix(".zip"))) &&
                $0.regularFileTarget != nil
        }.max { modified($0) < modified($1) }
    }

    private static func checkSize(_ zip: URL, minimum: Int64) throws {
        guard let file = zip.regularFileTarget else { throw Failure("Not the installer: the zip cannot be read.") }
        guard file.size > minimum else {
            let gb = String(format: "%.1f", Double(file.size) / 1e9)
            throw Failure("Not the full installer: this zip is \(gb) GB. Download the one with the full client (over 9 GB).")
        }
    }

    private static func isZip(_ file: URL) -> Bool {
        !file.isDirectory && file.pathExtension.lowercased() == "zip"
    }

    /// A zip passes on its size and listing, before anything extracts it.
    private static func checkZip(_ zip: URL, minimum: Int64) throws {
        try checkSize(zip, minimum: minimum)
        let list = try ProcessRunner.capture("/usr/bin/unzip", ["-Z1", zip.path])
            .split(whereSeparator: \.isNewline).map(String.init)
        guard let path = list.first(where: { isSetup(($0 as NSString).lastPathComponent) }) else {
            throw Failure("Not the installer: there is no setup .exe in it.")
        }
        let folder = (path as NSString).deletingLastPathComponent
        let siblings = list.filter { ($0 as NSString).deletingLastPathComponent == folder }
        try checkParts((path as NSString).lastPathComponent, names: siblings.map { ($0 as NSString).lastPathComponent })
    }

    private static func checkParts(_ exe: String, names: [String]) throws {
        let prefix = String(exe.dropLast(4)) + "-"
        let numbers = names.compactMap { name -> Int? in
            guard name.hasPrefix(prefix), name.hasSuffix(".bin") else { return nil }
            let digits = name.dropFirst(prefix.count).dropLast(4)
            guard let number = Int(digits), number > 0, String(number) == digits else { return nil }
            return number
        }
        guard !numbers.isEmpty else {
            throw Failure("Not the installer: its .bin files are missing. Choose the zip or its whole folder.")
        }
        for (index, number) in Set(numbers).sorted().enumerated() where index + 1 != number {
            throw Failure("Not the installer: \(prefix)\(index + 1).bin is missing. Extract the zip again.")
        }
    }

    private static func executable(in source: URL, extracted: Bool = false) throws -> URL {
        // A user can link a local installer. An archive must supply its own
        // executable and spans, not links to files outside the extraction.
        func usable(_ file: URL) -> Bool { extracted ? file.regularFile : file.regularFileTarget != nil }
        let exe: URL
        if source.isDirectory {
            guard let items = Files.fm.enumerator(at: source.resolvingSymlinksInPath(),
                                                 includingPropertiesForKeys: [.isRegularFileKey]) else {
                throw Failure("Not the installer: the folder cannot be read.")
            }
            var found: URL?
            for case let item as URL in items {
                if !extracted && items.level >= 3 { items.skipDescendants() }
                if isSetup(item.lastPathComponent), usable(item) { found = item; break }
            }
            guard let found else { throw Failure("No ROSOrigin-Full-Setup….exe in \(source.path). Download the installer zip from https://dl.rosorigin.com/mediafire") }
            exe = found
        } else {
            guard isSetup(source.lastPathComponent), usable(source) else {
                throw Failure("Choose the downloaded zip or ROSOrigin-Full-Setup….exe.")
            }
            exe = source
        }
        let siblings = try Files.fm.contentsOfDirectory(at: exe.parent.resolvingSymlinksInPath(),
                                                       includingPropertiesForKeys: [.isRegularFileKey])
        try checkParts(exe.lastPathComponent, names: siblings.filter(usable).map(\.lastPathComponent))
        let bytes = try Data(contentsOf: exe, options: .mappedIfSafe)
        guard bytes.range(of: Data("OBSIDIAN SOFTWARE DEVELOPMENT".utf8)) != nil else {
            throw Failure("Not the installer: it is not made by Obsidian Games.")
        }
        return exe
    }

    /// Why `file` is not the game's installer, or nil when it is.
    package static func problem(_ file: URL, minimumZip: Int64 = fullZipBytes) -> String? {
        do {
            if isZip(file) { try checkZip(file, minimum: minimumZip) } else { _ = try executable(in: file) }
            return nil
        } catch { return error.localizedDescription }
    }

    /// Runs `run` with the setup in `file`, after the checks `problem(_:)`
    /// makes. An extracted zip's setup is checked again: its listing can't
    /// show who made it.
    static func withInstaller(_ file: URL, in locations: Locations, report: Reporter, minimumZip: Int64 = fullZipBytes,
                              run: (URL) throws -> Void) throws {
        guard file.exists else { throw Failure("\(file.path) is not there.") }
        if isZip(file) {
            try checkZip(file, minimum: minimumZip)
            report.step("Extracting \(file.lastPathComponent)")
            let scratch = locations.build.appending(path: "game-setup")
            try Files.temporary(beside: scratch) { dir in
                try ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", file.path, dir.path], log: report.file)
                try run(executable(in: dir, extracted: true))
            }
        } else {
            try run(executable(in: file))
        }
    }
}

extension Installer {
    func installGame(from file: URL) throws {
        report.send(.phase(BundleInfo.appName))
        try wine.requireStopped()
        try engine.verifyPrebuilt()
        try verifyEngine()
        try Setup.withInstaller(file, in: locations, report: report) { setup in
            report.step("Running the Obsidian Games setup")
            try locations.build.makeDirectory()
            let log = locations.build.appending(path: "game-setup.log")
            try Files.removeFile(log)
            if try !wine.run(.setup(executable: setup, log: log)) {
                report.warn("The setup reported an error; checking what it installed.")
            }
            if let data = try? Data(contentsOf: log) { report.log(String(decoding: data, as: UTF8.self)) }
            wine.server("-w")
        }

        // The setup can return success even after rolling back its files.
        let registry = Registry(locations)
        guard let root = registry.gameFolder, root.isDirectory else {
            throw Failure("The setup did not finish: the game client is not on disk.")
        }
        guard registry.launcher != nil else { throw Failure("The setup did not finish: there is no obs_launcher.exe.") }
        report.step("Writing installs.json for the launcher")
        try GameIndex(locations: locations, report: report).write(root: root, version: registry.version)
        try configure()
        try verifyEngine()
        try Files.write(build.version + "\n", to: locations.ready)
    }
}
