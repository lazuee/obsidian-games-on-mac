import Foundation

package enum HelperErrorOutput {
    private static let prefix = "@error "

    package static func encode(_ message: String) -> String { prefix + message }

    // Startup diagnostics on stderr can accompany ogctl's error on stdout.
    static func decode(_ output: String) -> String? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text.replacingOccurrences(of: prefix, with: "")
    }
}
