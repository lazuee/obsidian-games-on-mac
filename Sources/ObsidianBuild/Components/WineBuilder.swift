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

    var usesPinnedSDK: Bool { component == .ntdll || component == .win32u || target.arch == .arm64 }

    func product(_ file: EngineDescriptor.Patch, variant: String) -> URL {
        work.appending(path: "build-\(variant)/\(makePath(file))")
    }

    /// Where make builds `file`: in the component's folder, or in its own for a
    /// module that ships with the component, as wow64win does with win32u.
    func makePath(_ file: EngineDescriptor.Patch) -> String {
        let output = output(file)
        let module = URL(filePath: output).deletingPathExtension().lastPathComponent
        let folder = module == URL(filePath: dll).deletingPathExtension().lastPathComponent ? dll : "dlls/\(module)"
        return "\(folder)/\(output)"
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
            for file in outputs {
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
                    valid = kind.hasPrefix("Mach-O") && kind.contains("shared library \(target.arch.rawValue)")
                } else {
                    let (format, machine) = file.target.hasPrefix("x86_64-") ? ("PE32+", "x86-64")
                        : file.target.hasPrefix("aarch64-") ? ("PE32+", "Aarch64") : ("PE32 ", "Intel 80386")
                    valid = kind.hasPrefix(format) && kind.contains("(DLL)") && kind.contains(machine)
                }
                guard valid else { throw Failure("Wrong binary type for \(binary.path): \(kind)") }
            }
        }
    }

    private func version() throws -> String {
        guard let file = outputs.first(where: { $0.mode == 0o755 }) ?? outputs.first else {
            throw Failure("Missing output for \(name).")
        }
        let title = component == .winemac ? "Mac driver" : component == .winecoreaudio ? "CoreAudio driver" : name
        let pe = target.arch == .x86_64 ? "x86_64-windows" : "aarch64-windows (ARM64X)"
        let platform = file.mode == 0o755 ? "\(target.arch.rawValue) unix side" : "\(pe) and i386-windows"
        let binary = product(file, variant: "patched")
        var text = "\(binary.lastPathComponent): Wine's \(title) (\(platform)) for the \(target.name) engine\n"
        text += pin.provenance + "\n"
        if target.arch == .arm64 {
            let version = URL(filePath: Self.sdk).deletingPathExtension().lastPathComponent.dropFirst("MacOSX".count)
            text += "configured as the engine (athei/mach9 build-wine.sh), macOS \(version) SDK, deployment target \(deploymentTarget)\n"
            if file.mode == 0o755 { text += "unsigned sha256 \(try Files.sha256(binary))\n" }
            if component == .winemac { text += "aarch64-windows/winemac.drv, i386-windows/winemac.drv: its PE sides, from the same build\n" }
        } else if usesPinnedSDK {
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
                try Files.copy(engine.libraries.appending(path: "\(unixFolder)/\(lib).so"), to: folder.appending(path: path))
                args += ["-o", path]
            }
        }
        args += outputs.map(makePath)
        try tools.run("make", args, in: folder, log: folder.appending(path: "make.log"))
    }
}
