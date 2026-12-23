import CoreGraphics
import Foundation

package struct Settings {
    private let values: [String: String]
    private let locations: Locations

    /// The settings a new config.conf starts with, and the values of those it leaves out.
    static let defaults: [(key: String, value: String, comment: String?)] = [
        ("WINEMSYNC", "1", nil),
        ("WINEDEBUG", "-all", "# Wine's log channels (-all = quiet)"),
        ("MAX_FPS", "60", "# The game's frame cap (frames per second; 0 matches the display)"),
        ("GAME_HDR", "0", "# 1 enables HDR boost; 0 keeps the game SDR."),
        ("DISCORD_RPC", "0", "# 1 shares the game's Rich Presence with Discord or Equibop."),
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

    func apply(to env: inout [String: String], engine: String) throws {
        env["WINEMSYNC"] = value("WINEMSYNC")
        env["WINEDEBUG"] = value("WINEDEBUG")
        env["WINE_MAC_DISCORD_RPC"] = value("DISCORD_RPC") == "1" ? "1" : nil
        env["RUST_LOG"] = values["RUST_LOG"] ?? env["RUST_LOG"] ?? "error"

        let cache = locations.cache.appending(path: "d3dcompiler/\(engine)")
        if let override = values["WINE_D3DCOMPILER_CACHE"] {
            env["WINE_D3DCOMPILER_CACHE"] = override
        } else if env["WINE_D3DCOMPILER_CACHE"] == nil, (try? cache.makeDirectory()) != nil {
            env["WINE_D3DCOMPILER_CACHE"] = "Z:" + cache.path.replacingOccurrences(of: "/", with: "\\")
        }

        let result = try RendererConfig.write(fps: value("MAX_FPS"), hdr: value("GAME_HDR"), in: locations)
        if result == .custom { env["WINE_MAC_CUSTOM_MTLD3D"] = "1" }
    }

    private func value(_ key: String) -> String {
        values[key] ?? Self.defaults.first { $0.key == key }?.value ?? ""
    }
}

/// The game's mtld3d.conf files, which carry the frame cap and HDR from
/// config.conf or the launcher's Settings menu (patch 027). A file the user
/// wrote is theirs: it is never replaced.
package enum RendererConfig {
    /// These exit codes are the Settings menu's ABI, not generic failures.
    package enum Result: Int32 { case written = 0, custom = 3, missing = 4 }

    private static let marker = "# written by Obsidian Games on Mac (launch.sh, MAX_FPS and GAME_HDR in config.conf)"
    /// What releases before HDR wrote; their files are still ours to update.
    private static let previous = "# written by Obsidian Games on Mac (launch.sh, MAX_FPS in config.conf)"

    /// Writes the file beside every ros64.exe in the game's folder and its
    /// subfolders. `custom` wins when any of them is the user's own.
    package static func write(fps: String, hdr: String, in locations: Locations,
                              refreshRate: @autoclosure () -> UInt = displayRefreshRate()) throws -> Result {
        let enable = ["1", "y", "yes", "true", "on"].contains(hdr)
        // Always write a cap. Without one mtld3d never holds the game back, and it spends
        // several cores and most of the GPU on frames that no display shows.
        let cap = UInt(fps).flatMap { $0 > 0 ? $0 : nil } ?? refreshRate()
        let text = "\(marker)\ncolor.hdr.enable = \(enable)\npresent.maxFps = \(cap)\n"
        let root = locations.client
        guard root.isDirectory else { return .missing }
        let children = try Files.fm.contentsOfDirectory(atPath: root.path)
            .filter { !$0.hasPrefix(".") }.map { root.appending(path: $0) }
        var result = Result.missing
        for folder in [root] + children where folder.appending(path: BundleInfo.gameProgram).regularFileTarget != nil {
            let conf = folder.appending(path: "mtld3d.conf")
            if conf.isLink { result = .custom; continue }
            if conf.exists {
                let first = conf.text?.components(separatedBy: .newlines).first
                guard first == marker || first == previous else { result = .custom; continue }
            }
            try Files.write(text, to: conf)
            if result != .custom { result = .written }
        }
        return result
    }

    /// The fastest connected display's rate, so that matching it slows none of them down,
    /// or 60 when macOS reports none.
    package static func displayRefreshRate() -> UInt {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(UInt32(displays.count), &displays, &count)
        let rates = displays.prefix(Int(count)).compactMap { CGDisplayCopyDisplayMode($0)?.refreshRate }
        let fastest = UInt((rates.max() ?? 0).rounded())
        return fastest > 0 ? fastest : 60
    }
}
