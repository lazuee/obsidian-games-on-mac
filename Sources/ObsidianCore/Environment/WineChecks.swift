import Foundation

extension Wine {
    static var hasRosetta: Bool { (try? ProcessRunner.run("/usr/bin/arch", ["-x86_64", "/usr/bin/true"])) == 0 }

    func checkHost(mebibytes: Int) throws {
        guard Self.hasRosetta else {
            throw Failure("Rosetta is not installed. Run in Terminal: softwareupdate --install-rosetta --agree-to-license")
        }
        try requireStopped()
        try locations.support.makeDirectory()
        try locations.cache.makeDirectory()
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: locations.support.path)
        if let available = attributes[.systemFreeSize] as? NSNumber, available.int64Value < mebibytes * 1_048_576 {
            throw Failure("Not enough free disk space (needs about \(mebibytes) MB).")
        }
    }

    // Both ARM64 and Intel prefixes can say win64. Check the PE signature,
    // COFF machine and DLL flag of the actual kernel instead.
    static func intelPrefix(_ prefix: URL) -> Bool {
        let kernel = prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        guard let pe = try? PEFile(url: kernel) else { return false }
        return pe.machine == .x64 && pe.is64Bit && pe.isDLL
    }

    func recoverBottle() throws {
        let prefix = locations.prefix
        try Files.recover(locations.engine.root)
        try Files.recover(prefix)
        guard prefix.exists else { return }
        if prefix.appending(path: "drive_c").isDirectory {
            guard Self.intelPrefix(prefix) else {
                throw Failure("This engine needs an x86_64 Wine prefix. Keep the existing bottle and use a separate one.")
            }
        } else if try !FileManager.default.contentsOfDirectory(atPath: prefix.path).isEmpty {
            throw Failure("The existing prefix has no drive_c. Back up and move \(prefix.path) first.")
        }
    }
}
