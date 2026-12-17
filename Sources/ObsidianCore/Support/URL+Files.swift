import Foundation

package extension URL {
    var parent: URL { deletingLastPathComponent() }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var executable: Bool { FileManager.default.isExecutableFile(atPath: path) }
    var isDirectory: Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
    var isLink: Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil }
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

    var permissions: Int? { (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? Int }
    var size: Int64 { (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int64 ?? 0 }

    func makeDirectory() throws {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
    }

    func relative(to base: URL) -> String {
        let start = base.path + "/"
        return path.hasPrefix(start) ? String(path.dropFirst(start.count)) : path
    }
}
