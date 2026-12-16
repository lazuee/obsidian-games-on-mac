import Foundation

package struct Settings {
    private let values: [String: String]

    static func writeDefaults() throws {
        guard !Paths.config.exists && !Paths.config.isLink else { return }
        let text = """
        # Obsidian Games on Mac: settings. Edit, then quit and open the app again.
        WINEMSYNC=1
        # Wine's log channels (-all = quiet)
        WINEDEBUG=-all
        # The game's frame cap (frames per second; 0 for none)
        MAX_FPS=60
        # 1 enables HDR boost; 0 keeps the game SDR.
        GAME_HDR=0

        """
        try Files.write(text, to: Paths.config)
    }

    init() throws {
        values = Paths.config.exists ? try Self.parse(String(contentsOf: Paths.config, encoding: .utf8)) : [:]
    }

    // Match the launcher's literal assignments (patch 027), including
    // quoted values, trailing comments and last assignment wins.
    static func parse(_ text: String) throws -> [String: String] {
        var settings: [String: String] = [:]
        let pattern = #"(?m)^[ \t]*(?:export[ \t]+)?(WINEMSYNC|WINEDEBUG|MAX_FPS|GAME_HDR|RUST_LOG|WINE_D3DCOMPILER_CACHE)=(?:\"([^\"\r\n]*)\"|'([^'\r\n]*)'|([^ \t\r\n]*))(?:[ \t]+#.*)?[ \t]*$"#
        let regex = try NSRegularExpression(pattern: pattern)
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let parts = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text) }
            settings[String(text[parts[0]])] = String(text[parts[1]])
        }
        return settings
    }

    func apply(to env: inout [String: String], engine: String) throws {
        env["WINEMSYNC"] = values["WINEMSYNC"] ?? "1"
        env["WINEDEBUG"] = values["WINEDEBUG"] ?? "-all"
        env["RUST_LOG"] = values["RUST_LOG"] ?? env["RUST_LOG"] ?? "error"

        let cache = Paths.cache.appending(path: "d3dcompiler/\(engine)")
        if let override = values["WINE_D3DCOMPILER_CACHE"] {
            env["WINE_D3DCOMPILER_CACHE"] = override
        } else if env["WINE_D3DCOMPILER_CACHE"] == nil, (try? cache.makeDirectory()) != nil {
            env["WINE_D3DCOMPILER_CACHE"] = "Z:" + cache.path.replacingOccurrences(of: "/", with: "\\")
        }

        let result = try Self.render(fps: values["MAX_FPS"] ?? "60", hdr: values["GAME_HDR"] ?? "0")
        if result == .custom { env["WINE_MAC_CUSTOM_MTLD3D"] = "1" }
    }

    // These exit codes are the Settings menu's ABI, not generic failures.
    package enum RendererResult: Int32 { case written = 0, custom = 3, missing = 4 }

    package static func render(fps: String, hdr: String) throws -> RendererResult {
        let marker = "# written by Obsidian Games on Mac (launch.sh, MAX_FPS and GAME_HDR in config.conf)"
        let previous = "# written by Obsidian Games on Mac (launch.sh, MAX_FPS in config.conf)"
        let enable = ["1", "y", "yes", "true", "on"].contains(hdr)
        var text = "\(marker)\ncolor.hdr.enable = \(enable)\n"
        if let limit = UInt(fps), limit > 0 { text += "present.maxFps = \(limit)\n" }
        let root = Paths.game.appending(path: "RosOrigin")
        guard root.isDirectory else { return .missing }
        let children = try Files.fm.contentsOfDirectory(atPath: root.path)
            .filter { !$0.hasPrefix(".") }.map { root.appending(path: $0) }
        var result = RendererResult.missing
        for folder in [root] + children where folder.appending(path: "ros64.exe").regularFileTarget != nil {
            let conf = folder.appending(path: "mtld3d.conf")
            if conf.isLink { result = .custom; continue }
            if conf.exists {
                let first = (try? String(contentsOf: conf, encoding: .utf8))?.components(separatedBy: .newlines).first
                guard first == marker || first == previous else { result = .custom; continue }
            }
            try Files.write(text, to: conf)
            if result != .custom { result = .written }
        }
        return result
    }
}
