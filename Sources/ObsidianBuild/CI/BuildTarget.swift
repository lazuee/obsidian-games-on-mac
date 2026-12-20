import Foundation
import ObsidianCore

/// One Wine component of one engine: what a CI matrix job builds.
struct BuildTarget: Hashable, Comparable, Sendable {
    let engine: EngineDescriptor
    let component: Component

    /// `<engine folder>/<component>`, as in `prebuilt/`.
    var name: String { "\(engine.folder)/\(component.rawValue)" }
    /// The name with no slash, which artifact names can't hold.
    var artifact: String { "\(engine.folder)-\(component.rawValue)" }

    init(_ engine: EngineDescriptor, _ component: Component) { (self.engine, self.component) = (engine, component) }

    /// `cx26/ntdll` or `cx26v030/ntdll`.
    init?(_ name: String) {
        let parts = name.split(separator: "/")
        guard parts.count == 2, let engine = EngineCatalog.find(String(parts[0])),
              let component = Component(rawValue: String(parts[1])) else { return nil }
        self.init(engine, component)
    }

    static func == (a: Self, b: Self) -> Bool { a.name == b.name }
    static func < (a: Self, b: Self) -> Bool { a.name < b.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}
