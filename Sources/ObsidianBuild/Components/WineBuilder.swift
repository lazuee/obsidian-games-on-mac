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

    private var freetype: String { "@loader_path/../../external/libfreetype.6.dylib" }

    mutating func prepareTools() throws {
        let bison = try tools.output("brew", ["--prefix", "bison"])
        // Only target-prefixed tools can precede Apple's host compiler.
        let cross = work.appending(path: "cross-bin")
        try Files.stage(cross) { stage in
            for item in try Files.fm.contentsOfDirectory(atPath: mingw.path)
            where item.hasPrefix("i686-w64-mingw32-") || item.hasPrefix("x86_64-w64-mingw32-") {
                try Files.fm.createSymbolicLink(at: stage.appending(path: item), withDestinationURL: mingw.appending(path: item))
            }
        }
        let path = tools.environment["PATH"] ?? "/usr/bin:/bin"
        tools.environment["PATH"] = "\(cross.path):\(bison)/bin:\(path):\(mingw.path)"
        tools.environment["ZERO_AR_DATE"] = "1"
        tools.environment["SOURCE_DATE_EPOCH"] = "0"
        if component.outputs.contains(where: { $0.mode == 0o755 }) {
            tools.environment["MACOSX_DEPLOYMENT_TARGET"] = BundleInfo.minimumSystem
        }
        if usesPinnedSDK { tools.environment["SDKROOT"] = Self.sdk }
        if component == .win32u {
            try Files.stage(work.appending(path: "ft-lib")) { stage in
                try Files.fm.createSymbolicLink(at: stage.appending(path: "libfreetype.dylib"),
                    withDestinationURL: engine.root.appending(path: "lib/external/libfreetype.6.dylib"))
            }
        }
    }

    func configure(source: URL, in folder: URL) throws {
        let disabled = [
            "gnutls", "sdl", "alsa", "capi", "cups", "dbus", "ffmpeg", "fontconfig", "gettext",
            "gphoto", "gssapi", "gstreamer", "hwloc", "inotify", "krb5", "netapi", "oss", "pcap",
            "pcsclite", "pulse", "sane", "udev", "usb", "v4l2", "vulkan", "wayland", "x",
        ]
        var flags = ["--host=x86_64-apple-darwin", "--enable-archs=i386,x86_64", "--with-coreaudio", "--with-mingw"]
        flags += disabled.map { "--without-" + $0 }
        let cross = ["CC=clang -arch x86_64", "CFLAGS=", "x86_64_CC=\(mingw.path)/x86_64-w64-mingw32-clang",
                     "i386_CC=\(mingw.path)/i686-w64-mingw32-clang"]
        let log = folder.appending(path: "configure.log")
        let configure = source.appending(path: "configure").path
        if usesPinnedSDK {
            flags += ["--with-opencl", "--with-unwind"]
            if component == .win32u {
                let include = try tools.output("brew", ["--prefix", "freetype"]) + "/include/freetype2"
                guard URL(filePath: include + "/ft2build.h").regularFile else { throw Failure("Needs Homebrew freetype.") }
                flags += ["--with-freetype", "FREETYPE_CFLAGS=-I\(include)", "FREETYPE_LIBS=-L\(work.path)/ft-lib -lfreetype",
                          "ac_cv_lib_soname_freetype=\(freetype)"]
            } else { flags.append("--without-freetype") }
            try tools.run("/usr/bin/arch", ["-x86_64", configure] + flags + cross + ["CROSSCC=clang -arch x86_64"],
                          in: folder, log: log)
            let header = try String(contentsOf: folder.appending(path: "include/config.h"), encoding: .utf8)
            let lines = Set(header.split(separator: "\n").map(String.init))
            guard lines.contains("#define HAVE_LIBUNWIND 1"), lines.contains("/* #undef HAVE_PIPE2 */"),
                  component != .win32u || lines.contains("#define SONAME_LIBFREETYPE \"\(freetype)\"") else {
                throw Failure("The generated config.h does not match the engine. See \(log.path).")
            }
        } else {
            let reproducible = "-g -O2 -ffile-prefix-map=\(work.path)=/\(name)"
            flags += cross + ["--without-freetype", "--without-opencl", "--without-unwind",
                              "x86_64_CFLAGS=\(reproducible)", "i386_CFLAGS=\(reproducible)"]
            try tools.run(configure, ["--build=x86_64-apple-darwin"] + flags, in: folder, log: log)
        }
    }
}
