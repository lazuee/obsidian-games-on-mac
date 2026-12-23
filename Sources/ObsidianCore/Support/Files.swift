import CryptoKit
import Foundation

package struct Failure: LocalizedError {
    package let errorDescription: String?
    package init(_ message: String) { errorDescription = message }

    /// A system call failed: `message`, then the reason errno holds.
    static func system(_ message: String) -> Failure { Failure("\(message): \(String(cString: strerror(errno)))") }
}

package extension URL {
    var parent: URL { deletingLastPathComponent() }
    var exists: Bool { Files.fm.fileExists(atPath: path) }
    var executable: Bool { Files.fm.isExecutableFile(atPath: path) }
    var isDirectory: Bool {
        var directory: ObjCBool = false
        return Files.fm.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
    var isLink: Bool { (try? Files.fm.destinationOfSymbolicLink(atPath: path)) != nil }
    var regularFile: Bool { (try? resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }

    // Match the old -f check for read-only inputs, not files we replace.
    var regularFileTarget: URL? {
        if regularFile { return self }
        guard isLink else { return nil }
        let target = resolvingSymlinksInPath()
        return target.regularFile ? target : nil
    }

    var physicalPath: String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    var permissions: Int? { (try? Files.fm.attributesOfItem(atPath: path)[.posixPermissions]) as? Int }
    var size: Int64 { (try? Files.fm.attributesOfItem(atPath: path)[.size]) as? Int64 ?? 0 }
    var modified: Date? { (try? resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }

    /// The file's text, or nil when it can't be read.
    var text: String? { try? String(contentsOf: self, encoding: .utf8) }
    /// What the folder holds, or nothing when it can't be read.
    var children: [URL] { (try? Files.fm.contentsOfDirectory(at: self, includingPropertiesForKeys: nil)) ?? [] }

    func makeDirectory() throws {
        try Files.fm.createDirectory(at: self, withIntermediateDirectories: true)
    }

    func relative(to base: URL) -> String {
        let start = base.path + "/"
        return path.hasPrefix(start) ? String(path.dropFirst(start.count)) : path
    }
}

package enum Files {
    package static var fm: FileManager { .default }

    package static func sha256(_ file: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: 4 << 20), !data.isEmpty { hash.update(data: data) }
        return hex(hash.finalize())
    }

    package static func sha256(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// The last `bytes` of a file, or all of a shorter one.
    static func tail(_ file: URL, bytes: Int) throws -> Data {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(max(0, file.size - Int64(bytes))))
        return try input.read(upToCount: bytes) ?? Data()
    }

    static func matches(_ source: URL, _ target: URL, mode: Int) -> Bool {
        source.regularFile && target.regularFile && target.permissions == mode &&
            fm.contentsEqual(atPath: source.path, andPath: target.path)
    }

    /// Runs `body` while this process holds `<target>.lock`.
    package static func locked<T>(_ target: URL, _ message: String, _ body: () throws -> T) throws -> T {
        let handle = try lock(target, message)
        defer { try? handle.close() }
        return try body()
    }

    /// Holds `<target>.lock` until the handle closes. Throws `message` when it can't.
    package static func lock(_ target: URL, _ message: String) throws -> FileHandle {
        try target.parent.makeDirectory()
        let fd = open(target.path + ".lock", O_CREAT | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure(message) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Failure(message)
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    package static func write(_ text: String, to destination: URL) throws {
        try publishFile(destination, mode: 0o644) { try Data(text.utf8).write(to: $0, options: .withoutOverwriting) }
    }

    package static func copy(_ source: URL, to destination: URL, mode: Int = 0o644) throws {
        guard source.regularFile else { throw Failure("Missing file: \(source.path)") }
        try publishFile(destination, mode: mode) { tmp in
            try fm.copyItem(at: source, to: tmp)
            _ = removexattr(tmp.path, "com.apple.quarantine", 0)
        }
    }

    package static func publishFile(_ dest: URL, mode: Int, produce: (URL) throws -> Void) throws {
        try dest.parent.makeDirectory()
        let tmp = dest.parent.appending(path: ".new-\(UUID())")
        defer { try? fm.removeItem(at: tmp) }
        try produce(tmp)
        guard chmod(tmp.path, mode_t(mode)) == 0, rename(tmp.path, dest.path) == 0 else {
            throw Failure.system("Could not write \(dest.path)")
        }
    }

    static func previous(_ dest: URL) -> URL { URL(filePath: dest.path + ".og-previous") }

    // An interrupted install from the shell-based releases may have left only the backup.
    package static func recover(_ dest: URL) throws {
        let old = previous(dest)
        if !dest.exists, old.isDirectory, !old.isLink { try fm.moveItem(at: old, to: dest) }
    }

    package static func temporary<T>(beside dest: URL, _ body: (URL) throws -> T) throws -> T {
        try dest.parent.makeDirectory()
        let dir = dest.parent.appending(path: "\(dest.lastPathComponent).stage.\(UUID())")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        return try body(dir)
    }

    // Resolving symlinks on a nonexistent export path can leave aliases
    // intact. Check the existing ancestor before creating any directories.
    package static func requireOutside(_ directory: URL, of source: URL) throws {
        var ancestor = directory.absoluteURL
        while !ancestor.exists && ancestor.path != "/" { ancestor.deleteLastPathComponent() }
        var relation: FileManager.URLRelationship = .other
        try fm.getRelationship(&relation, ofDirectoryAt: source, toItemAt: ancestor.resolvingSymlinksInPath())
        guard relation == .other else {
            throw Failure("Choose a location for \(directory.path) outside \(source.path).")
        }
    }

    // Unlike a replacement, a new export must never displace an existing user directory.
    package static func publishNewDirectory(_ destination: URL, populate: (URL) throws -> Void) throws {
        guard !destination.exists, !destination.isLink else { throw Failure("Choose a new directory: \(destination.path).") }
        try temporary(beside: destination) { stage in
            try populate(stage)
            guard renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                throw Failure.system("Could not publish \(destination.path)")
            }
        }
    }

    // Swap on the same volume: on failure the live directory is untouched. The old
    // tree only becomes scratch space once the replacement is completely published.
    package static func stage(_ dest: URL, cloning source: URL? = nil, populate: (URL) throws -> Void) throws {
        try recover(dest)
        guard dest.path != "/", !dest.isLink, !dest.exists || dest.isDirectory else {
            throw Failure("Cannot replace \(dest.path).")
        }
        // A first script sync has no previous contents to preserve.
        let original = source?.path == dest.path && !dest.exists ? nil : source
        if let original {
            guard original.isDirectory, !original.isLink else { throw Failure("Cannot clone \(original.path).") }
            try requireOutside(dest.parent, of: original)
        }
        try temporary(beside: dest) { work in
            let staged = work.appending(path: dest.lastPathComponent)
            if let original {
                // Always try to share APFS blocks where
                // possible and copy normally across volumes or on other disks.
                if clonefile(original.path, staged.path, 0) != 0 {
                    guard errno == EXDEV || errno == ENOTSUP else {
                        throw Failure.system("Could not clone \(original.path)")
                    }
                    try fm.copyItem(at: original, to: staged)
                }
            } else {
                try staged.makeDirectory()
            }
            try populate(staged)
            let flag = dest.exists ? RENAME_SWAP : RENAME_EXCL
            guard renamex_np(staged.path, dest.path, UInt32(flag)) == 0 else {
                throw Failure.system("Could not replace \(dest.path)")
            }
        }
    }

    /// Removes a folder that holds nothing, or only what Finder leaves in one it showed.
    @discardableResult
    static func removeEmptyDirectory(_ directory: URL) -> Bool {
        if !directory.isLink, (try? fm.contentsOfDirectory(atPath: directory.path)) == [".DS_Store"] {
            unlink(directory.appending(path: ".DS_Store").path)
        }
        return rmdir(directory.path) == 0
    }

    package static func removeFile(_ file: URL) throws {
        if unlink(file.path) != 0 && errno != ENOENT { throw Failure("Could not remove \(file.path).") }
    }
}
