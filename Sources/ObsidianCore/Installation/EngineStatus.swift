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

extension Installer {
    package func status() -> EngineStatus {
        let reg = Registry(locations)
        let game = locations.ready.regularFileTarget != nil && reg.launcher != nil
        let facts = StatusFacts(
            game: game,
            engineIssue: engine.issue?.relative(to: locations.resources),
            intelPrefix: Wine.intelPrefix(locations.prefix),
            unpatched: engine.unpatched().map { $0.relative(to: locations.resources) },
            missing: AppBundles.missing(in: locations, build: build) + reg.missing,
            // Drift doesn't count without the game, so don't compare every resource.
            drift: game ? ResourceSync.drift(in: locations, from: build) : [],
            server: wine.serverRunning())
        return EngineStatus(title: engine.descriptor.title, name: engine.descriptor.name, facts: facts)
    }
}

/// What `Installer.status()` reads from the bottle. Deciding from it reads nothing.
struct StatusFacts {
    /// The ready marker and the launcher the setup registered.
    var game: Bool
    /// The first file showing the engine is not the expected build.
    var engineIssue: String?
    var intelPrefix: Bool
    /// Engine files that are not patched yet.
    var unpatched: [String]
    /// Missing app bundles and registry settings.
    var missing: [String]
    /// Bottle resources that differ from the app's own.
    var drift: [String]
    var server: Bool
}

extension EngineStatus {
    /// Only a usable engine can be synced. Anything else needs Install Engine.
    init(title: String, name: String, facts: StatusFacts) {
        let usable = facts.engineIssue == nil && facts.intelPrefix
        var changes = facts.unpatched + facts.missing
        if let issue = facts.engineIssue, !facts.unpatched.contains(issue) { changes.append(issue) }
        if facts.game { changes += facts.drift }
        self.init(title: title, name: name, engine: usable && facts.unpatched.isEmpty, game: facts.game,
                  server: facts.server, patches: !usable ? .engine : changes.isEmpty ? .ok : .update,
                  unpatched: changes)
    }
}
