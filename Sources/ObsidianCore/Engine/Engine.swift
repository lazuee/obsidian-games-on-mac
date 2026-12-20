import Foundation

/// One engine tree, checked against one descriptor and patched from one
/// prebuilt folder. A staged tree answers the same way as the published one,
/// so status, repair and installation share these checks.
package struct Engine: Sendable {
    package let descriptor: EngineDescriptor
    package let layout: EngineLayout
    let prebuilt: URL

    package init(_ descriptor: EngineDescriptor, root: URL, prebuilt: URL) {
        self.descriptor = descriptor
        layout = EngineLayout(root: root, for: descriptor)
        self.prebuilt = prebuilt
    }

    /// The same engine and prebuilt files at another root, such as a stage.
    func at(_ root: URL) -> Engine { Engine(descriptor, root: root, prebuilt: prebuilt) }

    package func verifyPrebuilt() throws { try descriptor.verifyPrebuilt(at: prebuilt) }

    /// The first file showing this tree is not the descriptor's engine, or
    /// nil. Sync can restore a live file only when its original is still
    /// available, so a patched file is judged by its backup.
    var issue: URL? {
        guard (try? String(contentsOf: layout.stamp, encoding: .utf8).trimmingCharacters(in: .newlines))
                == descriptor.marker else { return layout.stamp }
        return invalidOriginal
    }

    // The stamp is written last, so a freshly unpacked tree has none yet.
    private var invalidOriginal: URL? {
        // mach9's bin/wine is a link to the loader in its signed bundle.
        let root = layout.root.resolvingSymlinksInPath().path + "/"
        for tool in [layout.wine, layout.server] {
            guard let target = tool.regularFileTarget, target.executable,
                  target.resolvingSymlinksInPath().path.hasPrefix(root) else { return tool }
        }
        guard descriptor.validLoader(layout.loader) else { return layout.loader }
        for file in descriptor.files {
            let dest = layout.libraries.appending(path: file.target)
            let backup = dest.appendingPathExtension("stock")
            // A component first patched in a newer release has no backup yet.
            let original = backup.exists ? backup : dest
            guard original.regularFile, (try? Files.sha256(original)) == file.stock else { return original }
        }
        return nil
    }

    /// Live files that differ from their prebuilt replacement or have no backup.
    func unpatched() -> [URL] {
        descriptor.files.compactMap { file in
            let dest = layout.libraries.appending(path: file.target)
            guard dest.appendingPathExtension("stock").regularFile,
                  Files.matches(prebuilt.appending(path: file.source), dest, mode: file.mode) else { return dest }
            return nil
        }
    }

    /// Backs up each original once, then installs its replacement. Changes
    /// nothing when any original does not match the descriptor.
    func patch() throws {
        if let file = invalidOriginal {
            throw Failure("Wine does not match the expected build: \(file.relative(to: layout.root)). Choose Install Engine.")
        }
        for file in descriptor.files {
            let dest = layout.libraries.appending(path: file.target)
            let backup = dest.appendingPathExtension("stock")
            let src = prebuilt.appending(path: file.source)
            if !backup.exists { try Files.copy(dest, to: backup, mode: file.mode) }
            if !Files.matches(src, dest, mode: file.mode) { try Files.copy(src, to: dest, mode: file.mode) }
        }
        guard unpatched().isEmpty else { throw Failure("The staged Wine engine did not pass verification.") }
    }

    /// Unpacks the descriptor's archive into this (empty, staged) root and patches it.
    package func unpack(_ archive: URL, log: URL? = nil, beforePatch: () -> Void = {}) throws {
        try ProcessRunner.run("/usr/bin/tar", ["-xJf", archive.path, "-C", layout.root.path,
                                              "--strip-components", "1", "wine"], log: log)
        // Removing files from a signed loader bundle would break its seal.
        for name in ["include", "lib/wine/tests", "share/man"] where descriptor.tree.isEmpty {
            let dir = layout.root.appending(path: name)
            if dir.exists { try Files.fm.removeItem(at: dir) }
        }
        beforePatch()
        try patch()
    }

    func writeStamp() throws { try Files.write(descriptor.marker + "\n", to: layout.stamp) }
}
