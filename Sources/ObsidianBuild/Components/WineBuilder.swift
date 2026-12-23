import Foundation
import ObsidianCore

extension ComponentBuilder {
    var dll: String {
        switch component {
        case .winemac, .winecoreaudio: "dlls/\(name).drv"
        case .d3dcompiler: "dlls/d3dcompiler_47"
        default: "dlls/\(name)"
        }
    }

    var usesPinnedSDK: Bool { component == .ntdll || component == .win32u }

    func product(_ file: EngineDescriptor.Patch, variant: String) -> URL {
        work.appending(path: "build-\(variant)/\(dll)/\(output(file))")
    }

    func output(_ file: EngineDescriptor.Patch) -> String {
        String(file.source.dropFirst(name.count + 1))
    }

    mutating func buildWine() throws {
        for variant in ["stock", "patched"] {
            try clone(work.appending(path: "src-\(variant)"), patched: variant == "patched")
        }
        if component == .winemac { try checkCursor() }
        try prepareTools()
        for variant in ["stock", "patched"] { try make(variant) }
        try checkABI()
        try publish(version: version()) { stage in
            try Files.copy(source.appending(path: "COPYING.LIB"), to: stage.appending(path: "COPYING.LIB"))
            for file in component.outputs {
                let input = product(file, variant: "patched")
                let binary = stage.appending(path: output(file))
                if file.mode == 0o755 {
                    try Files.copy(input, to: binary, mode: file.mode)
                    if component == .winemac { try tools.run("strip", ["-S", "-x", binary.path]) }
                    try tools.run("codesign", ["--force", "--sign", "-", binary.path])
                    try tools.run("codesign", ["--verify", binary.path])
                } else {
                    try binary.parent.makeDirectory()
                    try tools.run(mingw.appending(path: "llvm-strip").path, ["--strip-debug", "-o", binary.path, input.path])
                    try Files.fm.setAttributes([.posixPermissions: file.mode], ofItemAtPath: binary.path)
                }
                let kind = try tools.output("/usr/bin/file", ["-b", binary.path])
                let valid: Bool
                if file.mode == 0o755 {
                    valid = kind.hasPrefix("Mach-O") && kind.contains("shared library x86_64")
                } else {
                    let x64 = file.target.hasPrefix("x86_64-")
                    valid = kind.hasPrefix(x64 ? "PE32+" : "PE32 ") && kind.contains("(DLL)") &&
                        kind.contains(x64 ? "x86-64" : "Intel 80386")
                }
                guard valid else { throw Failure("Wrong binary type for \(binary.path): \(kind)") }
            }
        }
    }

    private func version() throws -> String {
        guard let file = component.outputs.first(where: { $0.mode == 0o755 }) ?? component.outputs.first else {
            throw Failure("Missing output for \(name).")
        }
        let title = component == .winemac ? "Mac driver" : component == .winecoreaudio ? "CoreAudio driver" : name
        let folders = component.outputs.compactMap { $0.target.split(separator: "/").first }
        let platform = file.mode == 0o755 ? "x86_64 unix side" : folders.joined(separator: " and ")
        let binary = product(file, variant: "patched")
        var text = "\(binary.lastPathComponent): Wine's \(title) (\(platform)) for the \(EngineDescriptor.current.name) engine\n"
        text += component.archive.provenance + "\n"
        if usesPinnedSDK {
            let version = URL(filePath: Self.sdk).deletingPathExtension().lastPathComponent.dropFirst("MacOSX".count)
            text += "configured as the engine (athei/wine-build build-wine.sh), macOS \(version) SDK, unsigned sha256 \(try Files.sha256(binary))\n"
        } else if component == .winemac {
            text += "x86_64-windows/winemac.drv, i386-windows/winemac.drv: its PE sides, from the same build\n"
        }
        return text
    }

    private func make(_ variant: String) throws {
        let folder = work.appending(path: "build-\(variant)")
        print("[\(name)] building \(variant) (log: \(folder.path)/make.log)")
        try Files.stage(folder) { _ in }
        try configure(source: work.appending(path: "src-\(variant)"), in: folder)
        var args = ["-j\(ProcessInfo.processInfo.activeProcessorCount)"]
        if component == .winemac {
            // Only link against the pinned engine copies; make must not rebuild them.
            for lib in ["ntdll", "win32u"] {
                let path = "dlls/\(lib)/\(lib).so"
                try Files.copy(engine.libraries.appending(path: "x86_64-unix/\(lib).so"), to: folder.appending(path: path))
                args += ["-o", path]
            }
        }
        args += component.outputs.map { "\(dll)/\(output($0))" }
        try tools.run("make", args, in: folder, log: folder.appending(path: "make.log"))
    }
}
