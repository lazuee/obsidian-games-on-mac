import Foundation

/// A problem a Wine log shows, in plain words.
package enum LogFinding: Sendable, Equatable, Hashable {
    case missingDLL(String)
    case needsWineMono
    case needsGecko
    case usesPowerShell
    case crashed(String)

    package var text: String {
        switch self {
        case .missingDLL(let dll): "\(dll) is missing. The program needs it, and Wine did not find it."
        case .needsWineMono: "The program needs .NET Framework, which Wine provides as Wine Mono, and Wine Mono is not installed."
        case .needsGecko: "The program needs Wine Gecko, and Wine Gecko is not installed."
        case .usesPowerShell: "The program runs PowerShell, which Wine does not provide."
        case .crashed(let what): "The program crashed: \(what)."
        }
    }
}

package enum LogExplainer {
    package static func findings(in log: String) -> [LogFinding] {
        var found: [LogFinding] = []
        func add(_ finding: LogFinding) { if !found.contains(finding) { found.append(finding) } }
        for line in log.split(whereSeparator: \.isNewline) {
            let text = String(line)
            if let dll = capture(#"Library ([^ ]+) \(which is needed by"#, text) {
                add(.missingDLL(dll.lowercased()))
            } else if text.contains("Wine Mono is not installed") || text.contains("mscoree") && text.contains("not installed") {
                add(.needsWineMono)
            } else if text.contains("Wine Gecko") && text.contains("not installed") || text.contains("Could not find Wine Gecko") {
                add(.needsGecko)
            } else if text.contains(":powershell:wmain stub") {
                add(.usesPowerShell)
            } else if let what = capture(#"(Unhandled (?:page fault|exception)[^\n]{0,80})"#, text) {
                add(.crashed(what))
            }
        }
        return found
    }

    private static func capture(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
