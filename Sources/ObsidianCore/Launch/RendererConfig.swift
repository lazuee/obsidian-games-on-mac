import Foundation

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
    package static func write(fps: String, hdr: String, in locations: Locations) throws -> Result {
        let enable = ["1", "y", "yes", "true", "on"].contains(hdr)
        var text = "\(marker)\ncolor.hdr.enable = \(enable)\n"
        if let limit = UInt(fps), limit > 0 { text += "present.maxFps = \(limit)\n" }
        let root = locations.game.appending(path: "RosOrigin")
        guard root.isDirectory else { return .missing }
        let children = try Files.fm.contentsOfDirectory(atPath: root.path)
            .filter { !$0.hasPrefix(".") }.map { root.appending(path: $0) }
        var result = Result.missing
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
