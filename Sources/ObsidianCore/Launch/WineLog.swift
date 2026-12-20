import Foundation

/// All engines append to wine.log. Only the launcher starts a new section.
struct WineLog {
    private static let marker = "=== Obsidian Games launch"
    private let fields: String

    init(engine: EngineDescriptor, build: Build) {
        // A checkout can get its version from the environment. Keep the header
        // to one line of version identifiers, never arguments or paths.
        func version(_ value: String?) -> String {
            guard let value, value.wholeMatch(of: /[a-zA-Z0-9._+-]+/) != nil else { return "unknown" }
            return value
        }
        let wine = engine.wineSource?.version?.replacingOccurrences(of: "Wine version ", with: "", options: .anchored)
        fields = "engine=\(engine.id) wine=\(version(wine)) app=\(version(build.version)) build=\(version(build.buildNumber))"
    }

    func header(at date: Date = .now) -> String {
        "\(Self.marker) \(date.ISO8601Format()) \(fields) ==="
    }

    static func summary(in log: String, for engineID: String) -> String {
        func explain(_ text: Substring) -> String {
            // Keep the expensive diagnostics to the last 2 MB, not the header search.
            let tail = String(decoding: text.utf8.suffix(2_000_000), as: UTF8.self)
            let found = LogExplainer.findings(in: tail)
            return found.isEmpty ? "none" : found.map(\.text).joined(separator: "\n")
        }

        // Search from the end without splitting the whole log. A quoted header isn't a boundary.
        let start = log.range(of: "\n" + marker, options: [.backwards, .literal])?.lowerBound ?? log.startIndex
        let section = log[start...].drop(while: \.isNewline)
        guard section.hasPrefix(marker) else {
            return "Unscoped (no launch header in this excerpt)\n" + explain(section)
        }
        let header = section.prefix { !$0.isNewline }
        guard let match = header.dropFirst(marker.count).wholeMatch(
            of: /\s\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ engine=([\w.-]+) wine=[\w.+-]+ app=[\w.+-]+ build=[\w.+-]+ ===/
        ) else { return "Unreadable launch header. See wine.log." }

        // Settings can change before the selected engine has ever launched.
        guard match.1 == engineID else {
            return "\(header)\nLast launch used a different engine. See wine.log."
        }
        return "\(header)\n" + explain(section[header.endIndex...])
    }
}
