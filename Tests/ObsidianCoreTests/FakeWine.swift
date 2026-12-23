import Foundation
@testable import ObsidianCore

/// Stands in for the engine's Wine. Each plan writes into the prefix what the
/// real program would leave there. Like wineserver, registry writes stay in
/// memory until the server is told to flush or quit.
final class FakeWine: Wine, @unchecked Sendable {
    struct Launched: Error { let plan: LaunchPlan }

    let locations: Locations
    var hasRosetta = true
    var freeBytes: Int64? = nil
    /// The COFF machine of the kernel32.dll a fresh boot leaves behind.
    var bootMachine: UInt16 = 0x8664
    var registryWorks = true
    /// Whether wineserver writes held registry changes to user.reg.
    var serverSaves = true
    /// Whether the setup leaves the game on disk, and what it exits with.
    var setupInstalls = true
    var setupSucceeds = true
    /// Pids that look like this bottle's Wine, and the signal that ends them.
    var running: [pid_t] = []
    var processesReadable = true
    var endsOn: Int32 = SIGTERM
    private(set) var signals: [Int32] = []
    private(set) var plans: [String] = []
    private var pending: [String: [(String, String)]] = [:]

    init(_ locations: Locations) { self.locations = locations }

    func run(_ plan: LaunchPlan) throws -> Bool {
        switch plan {
        case .boot(let prefix, let fresh):
            plans.append(fresh ? "boot fresh" : "boot")
            return try boot(prefix)
        case .registry(let args):
            plans.append("registry")
            guard registryWorks, args.count == 9, args[0] == "add", args[1].hasPrefix(#"HKCU\"#) else { return false }
            let value = args[7].replacingOccurrences(of: #"\"#, with: #"\\"#)
            pending[locations.prefix.path, default: []].append((String(args[1].dropFirst(5)), "\"\(args[3])\"=\"\(value)\""))
            return true
        case .setup:
            plans.append("setup")
            if setupInstalls { try installGame() }
            return setupSucceeds
        case .launcher:
            plans.append("launcher")
            return true
        }
    }

    func execute(_ plan: LaunchPlan) throws -> Never { throw Launched(plan: plan) }

    func processes(anywhere: Bool) throws -> [pid_t] {
        guard processesReadable else { throw Failure("Could not run ps.") }
        return running
    }

    func signal(_ pid: pid_t, _ signal: Int32) {
        signals.append(signal)
        if signal == endsOn { running.removeAll { $0 == pid } }
    }

    func server(_ action: String, prefix: URL?) {
        guard serverSaves, ["-k", "-w"].contains(action) else { return }
        let prefix = prefix ?? locations.prefix
        for (section, line) in pending.removeValue(forKey: prefix.path) ?? [] {
            Self.append(section, line, to: prefix.appending(path: "user.reg"))
        }
    }

    func serverRunning() -> Bool { false }

    @discardableResult
    private func boot(_ prefix: URL) throws -> Bool {
        // Wine takes a prefix with a damaged system.reg for a 32-bit one and stops.
        let system = prefix.appending(path: "system.reg")
        guard !system.exists || SharedRegistry.isValid(system) else { return false }
        let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        if !kernel.exists {
            try kernel.parent.makeDirectory()
            try peImage(machine: bootMachine, characteristics: 0x2022, magic: 0x20b).write(to: kernel)
        }
        let drive = prefix.appending(path: "dosdevices/c:")
        if !drive.isLink {
            try drive.parent.makeDirectory()
            try FileManager.default.createSymbolicLink(atPath: drive.path, withDestinationPath: "../drive_c")
        }
        try Self.startRegistry(in: prefix)
        return true
    }

    /// The registry files Wine makes for a prefix without them, with a new ID for the PC.
    static func startRegistry(in prefix: URL) throws {
        for name in ["system.reg", "user.reg", "userdef.reg"] {
            let file = prefix.appending(path: name)
            guard !file.exists else { continue }
            try Files.write("WINE REGISTRY Version 2\n\n#arch=win64\n", to: file)
            guard name == "system.reg" else { continue }
            append(#"Software\Microsoft\Cryptography"#, "\"MachineGuid\"=\"\(UUID())\"", to: file)
        }
    }

    private func installGame() throws {
        // The test bottle's prefix has a kernel but no drive mapping yet.
        try boot(locations.prefix)
        let client = locations.prefix.appending(path: "drive_c/ObsidianGames/RosOrigin")
        try Files.write("MZ launcher", to: client.appending(path: "obs_launcher.exe"))
        try Files.write("MZ game", to: client.appending(path: "x64/ros64.exe"))
        pending[locations.prefix.path, default: []] += [
            (#"Software\Obsidian Games\Games\ros-origin"#, #""InstallPath"="C:\\ObsidianGames\\RosOrigin""#),
            (#"Software\Obsidian Games\Games\ros-origin"#, #""Version"="1.0.0""#),
            (#"Software\Microsoft\Windows\CurrentVersion\Uninstall\ROSOrigin"#,
             #""DisplayIcon"="C:\\ObsidianGames\\RosOrigin\\obs_launcher.exe,0""#),
        ]
    }

    private static func append(_ section: String, _ line: String, to registry: URL) {
        // Wine saves through a link and leaves it in place.
        let file = registry.regularFileTarget ?? registry
        // It never saves a file it could not load.
        guard !file.exists || SharedRegistry.isValid(file) else { return }
        let escaped = section.replacingOccurrences(of: #"\"#, with: #"\\"#)
        let text = ((try? String(contentsOf: file, encoding: .utf8)) ?? "") + "\n[\(escaped)] 0\n\(line)\n"
        try? Files.write(text, to: file)
    }
}

extension Installer {
    /// The same bottle, with `wine` in place of the engine's.
    func with(_ wine: any Wine) throws -> Installer { try Installer(locations, build, wine: wine) }
}
