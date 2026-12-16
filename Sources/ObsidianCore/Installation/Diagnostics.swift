import Foundation

extension Installer {
    func collectLogs() throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = "Obsidian Games Logs \(formatter.string(from: Date()))"
        let desktop = Paths.path("OG_DESKTOP", Paths.home.appending(path: "Desktop"))
        let output = desktop.appending(path: "\(name).zip")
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
            for file in (try? Files.fm.contentsOfDirectory(at: Paths.logs, includingPropertiesForKeys: nil)) ?? [] {
                guard file.regularFile else { continue }
                attempt(file) {
                    let input = try FileHandle(forReadingFrom: file)
                    defer { try? input.close() }
                    try input.seek(toOffset: UInt64(max(0, file.size - 20_000_000)))
                    let tail = try input.read(upToCount: 20_000_000) ?? Data()
                    try Redaction.write(tail, to: folder.appending(path: file.lastPathComponent))
                }
            }
            for file in [Paths.config, Paths.ready] where file.regularFile {
                attempt(file) { try Redaction.write(Data(contentsOf: file), to: folder.appending(path: "our-files/\(file.lastPathComponent)")) }
            }
            report.send(.step("Looking for crash reports"))
            let reports = Paths.path("OG_REPORTS", Paths.home.appending(path: "Library/Logs/DiagnosticReports"))
            let files = try? Files.fm.contentsOfDirectory(at: reports, includingPropertiesForKeys: [.contentModificationDateKey])
            for file in files ?? [] where file.regularFile {
                guard ["wine", "ros64", "obs_launcher", "obsidian"].contains(where: file.lastPathComponent.lowercased().contains),
                      let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      date.timeIntervalSinceNow > -14 * 86400 else { continue }
                attempt(file) { try Redaction.write(Data(contentsOf: file), to: folder.appending(path: "crash-reports/\(file.lastPathComponent)")) }
            }
            report.send(.step("Describing the system"))
            let notes = skipped.isEmpty ? "" : "\n== files that could not be copied\n" + skipped.joined(separator: "\n")
            try Files.write(Redaction.apply(systemInfo() + notes), to: folder.appending(path: "system.txt"))
            report.send(.step("Zipping"))
            try Files.publishFile(output, mode: 0o600) { tmp in
                try ProcessRunner.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", folder.path, tmp.path])
            }
        }
        if Paths.env["OG_DESKTOP"] == nil { _ = try? ProcessRunner.run("/usr/bin/open", ["-R", output.path]) }
        return output
    }

    private func systemInfo() -> String {
        let rosetta = (try? ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"])) == 0
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let arch = try? ProcessRunner.capture("/usr/bin/uname", ["-m"])
        let renderer = engine.files.filter { $0.source.hasPrefix("mtld3d/") }.map { file in
            let live = Paths.layout.libraries.appending(path: file.target)
            return "\(file.target): \(live.exists ? "\(live.size) bytes" : "missing")"
        }
        let marker = try? String(contentsOf: Paths.layout.stamp, encoding: .utf8)
        let components = (try? Files.fm.contentsOfDirectory(atPath: Paths.prebuilt.path)) ?? []
        let versions = components.sorted().compactMap {
            try? String(contentsOf: Paths.prebuilt.appending(path: "\($0)/VERSION"), encoding: .utf8)
        }
        return """
        == macOS
        \(system) \(arch ?? "")
        == Rosetta
        \(rosetta ? "installed" : "unavailable")
        == status
        \(status().description)
        == engine
        \(marker ?? "missing")
        == game
        \(Registry().launcher?.path ?? "missing")
        == mtld3d in the engine
        \(renderer.joined(separator: "\n"))
        == prebuilt
        \(versions.joined(separator: "\n"))
        == shader caches
        \(ShaderCache.summary)
        == wineserver
        \(Wine.serverRunning() ? "running" : "stopped")
        == findings in wine.log
        \(logFindings())
        == executables
        \(executableFacts())
        == Wine processes
        \((try? Wine.processes()) ?? [])
        """
    }

    private func logFindings() -> String {
        guard let log = tail(of: Paths.wineLog) else { return "no wine.log" }
        let found = LogExplainer.findings(in: log)
        return found.isEmpty ? "none" : found.map(\.text).joined(separator: "\n")
    }

    /// The end of the log is where a failure shows, so only the last 2 MB are read.
    private func tail(of file: URL) -> String? {
        guard let input = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? input.close() }
        guard (try? input.seek(toOffset: UInt64(max(0, file.size - 2_000_000)))) != nil else { return nil }
        return String(decoding: (try? input.readToEnd()) ?? Data(), as: UTF8.self)
    }

    private func executableFacts() -> String {
        [("game", Paths.game.appending(path: "RosOrigin/x64/ros64.exe")), ("launcher", Registry().launcher)]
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
