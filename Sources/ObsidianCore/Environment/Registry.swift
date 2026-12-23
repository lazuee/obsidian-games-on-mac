import Foundation

struct Registry {
    struct Setting {
        let section, name, value, label: String
        init(_ section: String, _ name: String, _ value: String, _ label: String) {
            self.section = section
            self.name = name
            self.value = value
            self.label = label
        }
    }

    static let settings: [Setting] = {
        func section(_ program: String, _ key: String) -> String {
            #"Software\Wine\AppDefaults\"# + program + #"\"# + key
        }
        let launcher = section(BundleInfo.launcherProgram, "Mac Driver")
        let game = section(BundleInfo.gameProgram, "Mac Driver")
        return [
            // Let the display profile, not wined3d, control the gamma curve.
            Setting(#"Software\Wine\Mac Driver"#, "AllowSetGamma", "n", "display gamma"),
            Setting(launcher, "BorderLess", "y", "launcher title bar"),
            Setting(launcher, "MaxWidth", "0.76", "launcher width"),
            Setting(launcher, "MaxHeight", "0.73", "launcher height"),
            Setting(launcher, "RestoreAfter", "\(BundleInfo.gameProgram);\(BundleInfo.guardProgram)", "restore launcher"),
            // The game's version.dll loads the SDK responsible for opening its data packs.
            Setting(section(BundleInfo.gameProgram, "DllOverrides"), "version", "native,builtin", "game version.dll"),
            Setting(game, "QuitWithLauncher", "y", "close game with launcher"),
            Setting(game, "AllowResize", "y", "window resizing"),
            Setting(game, "NativeFullscreen", "y", "full screen"),
            Setting(game, "KeepFirstWindowPosition", "y", "window position"),
            Setting(game, "RawMouseGameControllerScale", "1.5", "mouse scale"),
            Setting(game, "RawMouseWhenCursorHidden", "y", "hidden cursor"),
            Setting(section(BundleInfo.gameProgram, "X11 Driver"), "GrabPointer", "n", "pointer grab"),
        ]
    }()

    private let locations: Locations
    private var sections: [String: [String: String]] = [:]
    private var icons: [String] = []
    private let game = #"Software\Obsidian Games\Games\"# + BundleInfo.gameSlug
    var version: String? { sections[game]?["Version"] }
    var gameFolder: URL? { sections[game]?["InstallPath"].flatMap(macPath) }

    init(_ locations: Locations) {
        self.init(contents: (try? Data(contentsOf: locations.prefix.appending(path: "user.reg"))) ?? Data(), in: locations)
    }

    init(contents data: Data, in locations: Locations) {
        self.locations = locations
        var section = ""
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if line.first == "[", let end = line.lastIndex(of: "]") {
                section = line[line.index(after: line.startIndex)..<end].replacingOccurrences(of: "\\\\", with: "\\")
            } else if line.first == "\"", line.last == "\"", let split = line.range(of: "\"=\"") {
                let key = String(line[..<split.lowerBound].dropFirst())
                let value = line[split.upperBound...].dropLast()
                    .replacingOccurrences(of: "\\\"", with: "").replacingOccurrences(of: "\\\\", with: "\\")
                if key == "DisplayIcon", section.hasPrefix(#"Software\Microsoft\Windows\CurrentVersion\Uninstall\"#) {
                    icons.append(value)
                }
                sections[section, default: [:]][key] = value
            }
        }
    }

    private func macPath(_ path: String) -> URL? {
        let parts = path.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 1, parts[0].first?.isLetter == true else { return nil }
        let drive = locations.prefix.appending(path: "dosdevices/\(parts[0].lowercased()):")
        guard drive.isDirectory, let root = drive.physicalPath else { return nil }
        let rest = parts[1].split(separator: "\\").joined(separator: "/")
        return URL(filePath: root).appending(path: rest)
    }

    /// The launcher the setup registered. A game kept from an earlier bottle isn't
    /// registered in this one, but its launcher is in the same folder.
    var launcher: URL? { registeredLauncher ?? SharedData(locations: locations).launcher }

    private var registeredLauncher: URL? {
        for icon in icons {
            let name = icon.replacingOccurrences(of: #",\s*-?[0-9]+$"#, with: "", options: .regularExpression)
            // Keep the registered working directory even for a symlink, but
            // don't follow a launcher name to an uninstaller.
            if let file = macPath(name), file.lastPathComponent == BundleInfo.launcherProgram,
               file.regularFileTarget?.lastPathComponent == BundleInfo.launcherProgram { return file }
        }
        return nil
    }

    /// What the setup registers for the launcher, for a kept game in a prefix the setup never ran in.
    /// Anything registered here already is the launcher's to change.
    private var unregisteredGame: [Setting] {
        guard sections[game]?["InstallPath"] == nil, registeredLauncher == nil,
              let version = GameIndex.installedVersion(in: locations) else { return [] }
        return [Setting(game, "InstallPath", Locations.windowsClient, "game folder"),
                Setting(game, "Version", version, "game version")]
    }

    private var pending: [Setting] {
        Self.settings.filter { sections[$0.section]?[$0.name] != $0.value } + unregisteredGame
    }
    var missing: [String] {
        pending.filter { $0.name != "GrabPointer" }.map { "\($0.label): \($0.section) \($0.name)" }
    }

    /// Writes the settings that differ, has wineserver save them, and reads
    /// user.reg again. Returns the settings that still did not take.
    func apply(via wine: any Wine) throws -> [String] {
        guard !pending.isEmpty else { return missing }
        try write(pending, via: wine)
        return Registry(locations).missing
    }

    private func write(_ settings: [Setting], via wine: any Wine) throws {
        defer { wine.flush() }
        for setting in settings {
            let args = ["add", "HKCU\\\(setting.section)", "/v", setting.name, "/t", "REG_SZ", "/d", setting.value, "/f"]
            guard try wine.run(.registry(args)) else {
                throw Failure("Could not configure \(setting.label). See \(locations.log.path).")
            }
        }
    }
}
