import Foundation

extension Wine {
    func checkHost(mebibytes: Int, rosetta: Bool = true) throws {
        guard !rosetta || hasRosetta else {
            throw Failure("Rosetta is not installed. Run in Terminal: softwareupdate --install-rosetta --agree-to-license")
        }
        try requireStopped()
        try locations.support.makeDirectory()
        try locations.cache.makeDirectory()
        if let available = freeBytes, available < Int64(mebibytes) * 1_048_576 {
            throw Failure("Not enough free disk space (needs about \(mebibytes) MB).")
        }
    }

    func recoverBottle() throws {
        let prefix = locations.prefix
        for engine in EngineCatalog.known { try Files.recover(locations.engine(for: engine).root) }
        try Files.recover(prefix)
        guard prefix.exists else { return }
        if prefix.appending(path: "drive_c").isDirectory {
            // A prefix an older release left at `prefix` may hold another arch;
            // installing the engine moves it to that arch's engine (adoptLegacyPrefix).
            guard Prefix.arch(prefix) != nil else {
                throw Failure("The existing prefix isn't a 64-bit Wine prefix. Keep the existing bottle and use a separate one.")
            }
        } else if try !FileManager.default.contentsOfDirectory(atPath: prefix.path).isEmpty {
            throw Failure("The existing prefix has no drive_c. Back up and move \(prefix.path) first.")
        }
    }
}

enum Prefix {
    // Both ARM64 and Intel prefixes can say win64. Check the PE signature,
    // COFF machine and DLL flag of the actual kernel instead.
    static func arch(_ prefix: URL) -> EngineDescriptor.Arch? {
        let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        guard let pe = try? PEFile(url: kernel), pe.is64Bit, pe.isDLL else { return nil }
        switch pe.machine {
        case .x64: return .x86_64
        case .arm64, .arm64ec: return .arm64
        default: return nil
        }
    }

    static func isIntel(_ prefix: URL) -> Bool { arch(prefix) == .x86_64 }

    /// Whether `engine` made the prefix, or updated it last.
    static func matches(_ prefix: URL, _ engine: EngineDescriptor) -> Bool { arch(prefix) == engine.arch }
}
