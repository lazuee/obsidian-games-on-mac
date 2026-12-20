import Foundation

extension Installer {
    /// Saves the user's engine in config.conf; nil returns to the automatic choice.
    /// The next Installer uses it.
    package func choose(engine id: String?) throws {
        if let id, !build.engines.available.contains(where: { $0.id == id }) {
            let ids = build.engines.available.map(\.id).joined(separator: ", ")
            throw Failure("This Mac can't run the engine \(id). Choose one of: \(ids), or auto.")
        }
        try Settings.setEngine(id, in: locations)
    }

    /// `ogctl engine list`: the selection for the next launch, not necessarily the running engine.
    package var engineList: String {
        let automatic = build.engines.automatic.id
        return build.engines.available.map { choice in
            let notes = [choice.id == engine.descriptor.id ? "selected" : nil,
                         choice.id == automatic ? "default" : nil].compactMap(\.self)
            let state = notes.isEmpty ? nil : "(\(notes.joined(separator: ", ")))"
            return [choice.id, choice.choiceTitle, state, choice.experimentalWarning]
                .compactMap(\.self).joined(separator: "\t")
        }.joined(separator: "\n")
    }
}
