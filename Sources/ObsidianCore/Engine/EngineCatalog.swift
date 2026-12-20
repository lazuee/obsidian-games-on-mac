import Foundation

/// The engines this build knows and the Mac it runs on. Only engines that run
/// on this macOS are offered; the rest stay hidden.
package struct EngineCatalog: Sendable {
    package static let known: [EngineDescriptor] = [.cx26v030, .mach9v040, .mach9v081]

    package let engines: [EngineDescriptor]
    package let system: MacOS
    package let rosetta: Bool

    package init(engines: [EngineDescriptor] = Self.known, system: MacOS = .current, rosetta: Bool = Rosetta.installed) {
        (self.engines, self.system, self.rosetta) = (engines, system, rosetta)
    }

    package var available: [EngineDescriptor] { engines.filter { $0.systems.contains(system) } }

    /// CrossOver while Rosetta is installed, otherwise native ARM64.
    package var automatic: EngineDescriptor {
        let offered = available
        let preferred = offered.first { $0.needsRosetta == rosetta }
        return preferred ?? offered.first ?? engines[0]
    }

    /// The engine `setting` names, or the automatic one when it names none
    /// this Mac can run.
    package func resolve(_ setting: String?) -> EngineDescriptor {
        available.first { $0.id == setting } ?? automatic
    }

    /// A known engine by its id or its folder name.
    package static func find(_ name: String) -> EngineDescriptor? {
        known.first { $0.id == name || $0.folder == name }
    }

    package func engine(for locations: Locations) -> EngineDescriptor {
        resolve((try? Settings(locations))?.engine)
    }
}

package enum Rosetta {
    // The runtime ships with Rosetta, so its presence answers without starting a process.
    package static var installed: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }
}
