import Foundation

package struct EngineStatus: Sendable, CustomStringConvertible {
    package enum Patches: String, Sendable { case engine, update, ok }
    package let title, name: String
    package let engine, game, server: Bool
    package let patches: Patches
    package let unpatched: [String]
    package var needsSync: Bool { game && patches == .update }
    package var ready: Bool { engine && game && patches == .ok }

    /// The key=value lines of the shell releases' `build.sh status`, kept as
    /// they were: `ready=yes` means the engine and game are installed, even
    /// when `patches=update` says a sync is due. The `ready` property also
    /// requires that sync.
    package var description: String {
        var lines = ["engine_title=\(title)", "engine_name=\(name)", "engine=\(engine ? "ok" : "missing")",
                     "patched=\(engine ? "ok" : "missing")", "patches=\(patches.rawValue)"]
        lines += unpatched.map { "unpatched_file=\($0)" }
        lines += ["game=\(game ? "ok" : "missing")", "ready=\(engine && game ? "yes" : "no")",
                  "wineserver=\(server ? "running" : "stopped")"]
        return lines.joined(separator: "\n")
    }
}
