import Foundation

/// What an action reports while it runs.
package enum InstallEvent: Sendable {
    case phase(String), step(String), warning(String), download(Int64, Int64), done(String)
}

struct Reporter: Sendable {
    let send: @Sendable (InstallEvent) -> Void
    let file: URL

    func log(_ message: String) {
        guard let handle = try? ProcessRunner.appendHandle(file) else { return }
        defer { try? handle.close() }
        try? handle.write(contentsOf: Data("\(Date().ISO8601Format()) \(message)\n".utf8))
    }

    func step(_ message: String) {
        log(message)
        send(.step(message))
    }

    func warn(_ message: String) {
        log("WARNING: \(message)")
        send(.warning(message))
    }
}

/// What the app shows of an action, built from its events in the order they arrive.
package struct InstallProgress: Sendable, Equatable {
    package private(set) var phase = ""
    package private(set) var step = ""
    package private(set) var fraction: Double?
    package private(set) var warning = ""
    package private(set) var problem = ""
    package private(set) var done = false
    package var failed: Bool { !problem.isEmpty }

    package init() {}

    /// A new action: nothing from the last one carries over.
    package static var starting: Self {
        var progress = Self()
        progress.phase = "Starting"
        return progress
    }

    package mutating func apply(_ event: InstallEvent) {
        switch event {
        case .phase(let text): phase = text; step = ""; fraction = nil
        case .step(let text): step = text; fraction = nil
        case .warning(let text): warning = text
        case .download(let bytes, let total):
            fraction = Double(bytes) / Double(total)
            step = "Downloading Wine engine (\(bytes / 1_048_576) of \(total / 1_048_576) MB)"
        case .done(let text):
            done = true
            phase = "Done"
            step = text
            fraction = nil
        }
    }

    package mutating func fail(_ text: String) {
        problem = text
        phase = "Failed"
        step = ""
        done = false
        fraction = nil
    }
}
