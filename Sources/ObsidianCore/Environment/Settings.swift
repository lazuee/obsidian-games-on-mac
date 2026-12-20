import Foundation

package struct Settings {
    private let values: [String: String]
    private let locations: Locations

    /// The settings a new config.conf starts with, and the values of those it leaves out.
    static let defaults: [(key: String, value: String, comment: String?)] = [
        ("WINEMSYNC", "1", nil),
        ("WINEDEBUG", "-all", "# Wine's log channels (-all = quiet)"),
        ("MAX_FPS", "60", "# CrossOver: frame limit in frames per second (0 for no limit)"),
        ("GAME_HDR", "0", "# CrossOver: 1 enables HDR boost; 0 keeps the game in SDR."),
        ("DISCORD_RPC", "0", "# CrossOver: 1 shares the game's Rich Presence with Discord or Equibop."),
        ("WINE_ENGINE", "", "# The Wine engine's id (ogctl engine list); empty picks one for this Mac"),
    ]

    static var defaultText: String {
        let lines = defaults.map { ($0.comment.map { $0 + "\n" } ?? "") + "\($0.key)=\($0.value)\n" }
        return "# Obsidian Games on Mac: settings. Edit, then quit and open the app again.\n" + lines.joined()
    }

    static func writeDefaults(_ locations: Locations) throws {
        let config = locations.config
        guard !config.exists && !config.isLink else { return }
        try Files.write(defaultText, to: config)
    }

    init(_ locations: Locations) throws {
        let config = locations.config
        values = config.exists ? try Self.parse(String(contentsOf: config, encoding: .utf8)) : [:]
        self.locations = locations
    }

    // Match the launcher's literal assignments (patch 027), including
    // quoted values, trailing comments and last assignment wins.
    static func parse(_ text: String) throws -> [String: String] {
        var settings: [String: String] = [:]
        let keys = (defaults.map(\.key) + ["RUST_LOG", "WINE_D3DCOMPILER_CACHE"]).joined(separator: "|")
        let pattern = #"(?m)^[ \t]*(?:export[ \t]+)?("# + keys + #")=(?:\"([^\"\r\n]*)\"|'([^'\r\n]*)'|([^ \t\r\n]*))(?:[ \t]+#.*)?[ \t]*$"#
        let regex = try NSRegularExpression(pattern: pattern)
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let parts = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text) }
            settings[String(text[parts[0]])] = String(text[parts[1]])
        }
        return settings
    }

    func apply(to env: inout [String: String], engine: EngineDescriptor) throws {
        env["WINEMSYNC"] = value("WINEMSYNC")
        env["WINEDEBUG"] = value("WINEDEBUG")
        env["WINE_MAC_DISCORD_RPC"] = engine.supportsDiscordRPC && value("DISCORD_RPC") == "1" ? "1" : nil
        env["RUST_LOG"] = values["RUST_LOG"] ?? env["RUST_LOG"] ?? "error"

        let cache = locations.cache.appending(path: "d3dcompiler/\(engine.name)")
        if let override = values["WINE_D3DCOMPILER_CACHE"] {
            env["WINE_D3DCOMPILER_CACHE"] = override
        } else if env["WINE_D3DCOMPILER_CACHE"] == nil, (try? cache.makeDirectory()) != nil {
            env["WINE_D3DCOMPILER_CACHE"] = "Z:" + cache.path.replacingOccurrences(of: "/", with: "\\")
        }

        // Only the app-managed mtld3d build gets a config file and Settings controls.
        guard engine.renderer != nil else { return }
        env["WINE_MAC_MTLD3D_WRITER"] = locations.writer.path
        let result = try RendererConfig.write(fps: value("MAX_FPS"), hdr: value("GAME_HDR"), in: locations)
        if result == .custom { env["WINE_MAC_CUSTOM_MTLD3D"] = "1" }
    }

    /// The engine id the user chose, or nil for the automatic choice.
    var engine: String? { values["WINE_ENGINE"].flatMap { $0.isEmpty ? nil : $0 } }

    /// Sets the engine in config.conf, keeping every other line as written.
    static func setEngine(_ id: String?, in locations: Locations) throws {
        try writeDefaults(locations)
        // A linked config.conf stays a link, as the launcher's Settings keeps it.
        let config = locations.config.resolvingSymlinksInPath()
        var lines = try String(contentsOf: config, encoding: .utf8).components(separatedBy: "\n")
        let assignment = try NSRegularExpression(pattern: #"^[ \t]*(?:export[ \t]+)?WINE_ENGINE="#)
        let line = "WINE_ENGINE=\(id ?? "")"
        // The last assignment wins, so replacing it is enough.
        if let index = lines.lastIndex(where: { assignment.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }) {
            lines[index] = line
        } else {
            if lines.last == "" { lines.removeLast() }
            lines += [line, ""]
        }
        try Files.write(lines.joined(separator: "\n"), to: config)
    }

    private func value(_ key: String) -> String {
        values[key] ?? Self.defaults.first { $0.key == key }?.value ?? ""
    }
}
