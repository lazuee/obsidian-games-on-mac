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

// ogctl keeps the progress lines the shell scripts printed, for anything still parsing them.
extension InstallEvent {
    package var helperLine: String {
        switch self {
        case .phase(let text): "@phase \(text)"
        case .step(let text): "@step \(text)"
        case .warning(let text): "@warn \(text)"
        case .download(let bytes, let total): "@progress Wine engine \(bytes) \(total)"
        case .done(let text): text.isEmpty ? "@done" : "@done \(text)"
        }
    }
}
