import Foundation

package struct EngineStatus: Sendable, CustomStringConvertible {
    package enum Patches: String, Sendable { case engine, update, ok }
    package let id, title, name: String
    package let engine, game, server: Bool
    package let patches: Patches
    package let unpatched: [String]
    var experimentalWarning: String?
    /// The engine and the game are installed, though a sync may be due.
    package var installed: Bool { engine && game }
    package var needsSync: Bool { game && patches == .update }
    /// Installed with nothing to sync: the app can launch straight away.
    package var ready: Bool { installed && patches == .ok }

    /// The key=value lines of the shell releases' `build.sh status`, kept as
    /// they were for older callers: `ready=yes` means installed.
    package var description: String {
        var lines = ["engine_title=\(title)", "engine_name=\(name)", "engine=\(engine ? "ok" : "missing")",
                     "patched=\(engine ? "ok" : "missing")", "patches=\(patches.rawValue)"]
        lines += unpatched.map { "unpatched_file=\($0)" }
        lines += ["game=\(game ? "ok" : "missing")", "ready=\(installed ? "yes" : "no")",
                  "wineserver=\(server ? "running" : "stopped")", "engine_id=\(id)"]
        return lines.joined(separator: "\n")
    }
}

extension Installer {
    package func status() -> EngineStatus {
        let reg = Registry(locations)
        let game = locations.ready.regularFileTarget != nil && reg.launcher != nil
        let facts = StatusFacts(
            game: game,
            engineIssue: engine.issue.map(locations.label),
            prefixMatches: Prefix.matches(locations.prefix, engine.descriptor),
            unpatched: engine.unpatched().map(locations.label),
            missing: AppBundles.missing(in: locations, build: build) + reg.missing +
                SharedData(locations: locations).unlinked(in: locations.prefix).map(locations.label),
            // Drift doesn't count without the game, so don't compare every resource.
            drift: game ? ResourceSync.drift(in: locations, from: build) : [],
            server: wine.serverRunning())
        return EngineStatus(id: engine.descriptor.id, title: engine.descriptor.title, name: engine.descriptor.name,
                            facts: facts, experimentalWarning: engine.descriptor.experimentalWarning)
    }
}

/// What `Installer.status()` reads from the bottle. Deciding from it reads nothing.
struct StatusFacts {
    /// The ready marker and the launcher the setup registered.
    var game: Bool
    /// The first file showing the engine is not the expected build.
    var engineIssue: String?
    /// The engine's own prefix exists and has its arch.
    var prefixMatches: Bool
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
    init(id: String, title: String, name: String, facts: StatusFacts, experimentalWarning: String? = nil) {
        let usable = facts.engineIssue == nil && facts.prefixMatches
        var changes = facts.unpatched + facts.missing
        if let issue = facts.engineIssue, !facts.unpatched.contains(issue) { changes.append(issue) }
        if facts.game { changes += facts.drift }
        self.init(id: id, title: title, name: name, engine: usable && facts.unpatched.isEmpty, game: facts.game,
                  server: facts.server, patches: !usable ? .engine : changes.isEmpty ? .ok : .update,
                  unpatched: changes, experimentalWarning: experimentalWarning)
    }
}
