import Foundation

extension Installer {
    func collectLogs() throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = "Obsidian Games Logs \(formatter.string(from: Date()))"
        let output = locations.home.appending(path: "Desktop/\(name).zip")
        let redaction = Redaction(home: locations.home)
        report.send(.phase("Collecting"))
        try Files.temporary(beside: Files.fm.temporaryDirectory.appending(path: "logs")) { work in
            let folder = work.appending(path: name)
            try folder.makeDirectory()
            // One unreadable file must not cost the user the whole report.
            var skipped: [String] = []
            func attempt(_ file: URL, _ copy: () throws -> Void) {
                do { try copy() } catch { skipped.append("\(file.path): \(error.localizedDescription)") }
            }
            report.send(.step("Copying logs"))
            for file in (try? Files.fm.contentsOfDirectory(at: locations.logs, includingPropertiesForKeys: nil)) ?? [] {
                guard file.regularFile else { continue }
                attempt(file) {
                    try redaction.write(Files.tail(file, bytes: 20_000_000),
                                        to: folder.appending(path: file.lastPathComponent))
                }
            }
            for file in [locations.config, locations.ready] where file.regularFile {
                attempt(file) { try redaction.write(Data(contentsOf: file), to: folder.appending(path: "our-files/\(file.lastPathComponent)")) }
            }
            report.send(.step("Looking for crash reports"))
            let reports = locations.home.appending(path: "Library/Logs/DiagnosticReports")
            let files = try? Files.fm.contentsOfDirectory(at: reports, includingPropertiesForKeys: [.contentModificationDateKey])
            for file in files ?? [] where file.regularFile {
                guard ["wine", "ros64", "agc", "obs_launcher", "obsidian"].contains(where: file.lastPathComponent.lowercased().contains),
                      let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      date.timeIntervalSinceNow > -14 * 86400 else { continue }
                attempt(file) { try redaction.write(Data(contentsOf: file), to: folder.appending(path: "crash-reports/\(file.lastPathComponent)")) }
            }
            report.send(.step("Describing the system"))
            let notes = skipped.isEmpty ? "" : "\n== files that could not be copied\n" + skipped.joined(separator: "\n")
            try Files.write(redaction.apply(systemInfo() + notes), to: folder.appending(path: "system.txt"))
            report.send(.step("Zipping"))
            try Files.publishFile(output, mode: 0o600) { tmp in
                try ProcessRunner.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", folder.path, tmp.path])
            }
        }
        return output
    }

    private func systemInfo() -> String {
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let arch = try? ProcessRunner.capture("/usr/bin/uname", ["-m"])
        let renderer = engine.descriptor.files.filter { $0.source.hasPrefix("mtld3d/") }.map { file in
            let live = engine.layout.libraries.appending(path: file.target)
            return "\(file.target): \(live.exists ? "\(live.size) bytes" : "missing")"
        }
        let marker = try? String(contentsOf: engine.layout.stamp, encoding: .utf8)
        let components = (try? Files.fm.contentsOfDirectory(atPath: build.prebuilt.path)) ?? []
        let versions = components.sorted().compactMap {
            try? String(contentsOf: build.prebuilt.appending(path: "\($0)/VERSION"), encoding: .utf8)
        }
        return """
        == macOS
        \(system) \(arch ?? "")
        == Rosetta
        \(wine.hasRosetta ? "installed" : "unavailable")
        == status
        \(status().description)
        == engine
        \(marker ?? "missing")
        == game
        \(Registry(locations).launcher?.path ?? "missing")
        == mtld3d in the engine
        \(renderer.joined(separator: "\n"))
        == prebuilt
        \(versions.joined(separator: "\n"))
        == shader caches
        \(ShaderCache.summary(in: locations))
        == wineserver
        \(wine.serverRunning() ? "running" : "stopped")
        == findings in wine.log
        \(logFindings())
        == executables
        \(executableFacts())
        == Wine processes
        \((try? wine.processes()) ?? [])
        """
    }

    /// The end of the log is where a failure shows, so only the last 2 MB are read.
    private func logFindings() -> String {
        guard let log = try? Files.tail(locations.wineLog, bytes: 2_000_000) else { return "no wine.log" }
        let found = LogExplainer.findings(in: String(decoding: log, as: UTF8.self))
        return found.isEmpty ? "none" : found.map(\.text).joined(separator: "\n")
    }

    private func executableFacts() -> String {
        let registry = Registry(locations)
        let root = registry.gameFolder ?? locations.game.appending(path: "RosOrigin")
        // Newer clients have the launcher start AlphaGuard rather than
        // ros64.exe. Describe both, in the folder the registry names.
        let manifest = GameIndex.Manifest(root: root)
        let started = (registry.version ?? manifest?.version).flatMap {
            GameIndex.executable(in: root, manifest: manifest, version: $0)
        }
        var files: [(String, URL?)] = [("game", root.appending(path: GameIndex.defaultExecutable))]
        if let started, started != GameIndex.defaultExecutable { files.append(("launched \(started)", root.appending(path: started))) }
        files.append(("launcher", registry.launcher))
        return files
            .map { name, file in "\(name): \(file.map(describe) ?? "missing")" }
            .joined(separator: "\n")
    }

    private func describe(_ file: URL) -> String {
        guard file.regularFile else { return "missing" }
        guard let pe = try? PEFile(url: file) else { return "not a Windows executable" }
        let bits = pe.is64Bit ? "64-bit" : "32-bit"
        return "\(pe.machine), \(pe.subsystem), \(bits)\(pe.isDotNet ? ", .NET" : "")"
    }
}

/// Hides who the user is in files meant to be shared: the home folder becomes
/// `~` and the account name in a Mac or Windows path becomes `<user>`.
struct Redaction {
    let home: String
    let names: Set<String>

    func apply(_ text: String) -> String {
        // Only the whole name: /Users/alexander and /Users/alex.old are other
        // folders, but a sentence may end right after /Users/alex.
        let end = #"(?![\w-]|\.[\w-])"#
        var result = home.count > 1 ? replace(NSRegularExpression.escapedPattern(for: home) + end, in: text, with: "~") : text
        // Wine writes the same folder as Z:\Users\<name>, also with doubled
        // backslashes and in lower case.
        for name in names where !name.isEmpty {
            let pattern = #"(?i)([\\/]users[\\/]+)"# + NSRegularExpression.escapedPattern(for: name) + end
            result = replace(pattern, in: result, with: "$1<user>")
        }
        return result
    }

    private func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    func write(_ data: Data, to destination: URL) throws {
        try Files.write(apply(String(decoding: data, as: UTF8.self)), to: destination)
    }
}

extension Redaction {
    init(home: URL) { self.init(home: home.path, names: [home.lastPathComponent, NSUserName()]) }
}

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
