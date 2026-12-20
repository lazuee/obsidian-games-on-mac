import Foundation
import ObsidianCore

extension ComponentBuilder {
    private var freetype: String { "@loader_path/../../external/libfreetype.6.dylib" }

    mutating func prepareTools() throws {
        let bison = try tools.output("brew", ["--prefix", "bison"])
        // Only target-prefixed tools can precede Apple's host compiler.
        let cross = work.appending(path: "cross-bin")
        try Files.stage(cross) { stage in
            for item in try Files.fm.contentsOfDirectory(atPath: mingw.path)
            where crossPrefixes.contains(where: { item.hasPrefix($0 + "-w64-mingw32-") }) {
                try Files.fm.createSymbolicLink(at: stage.appending(path: item), withDestinationURL: mingw.appending(path: item))
            }
        }
        let path = tools.environment["PATH"] ?? "/usr/bin:/bin"
        tools.environment["PATH"] = "\(cross.path):\(bison)/bin:\(path):\(mingw.path)"
        tools.environment["ZERO_AR_DATE"] = "1"
        tools.environment["SOURCE_DATE_EPOCH"] = "0"
        if target.arch == .arm64 {
            tools.environment["MACOSX_DEPLOYMENT_TARGET"] = deploymentTarget
        } else if outputs.contains(where: { $0.mode == 0o755 }) {
            tools.environment["MACOSX_DEPLOYMENT_TARGET"] = BundleInfo.minimumSystem
        }
        if usesPinnedSDK { tools.environment["SDKROOT"] = Self.sdk }
        if usesFreetype {
            try Files.stage(work.appending(path: "ft-lib")) { stage in
                try Files.fm.createSymbolicLink(at: stage.appending(path: "libfreetype.dylib"),
                    withDestinationURL: engine.root.appending(path: "lib/external/libfreetype.6.dylib"))
            }
        }
    }

    private var crossPrefixes: [String] {
        target.arch == .x86_64 ? ["i686", "x86_64"] : ["aarch64", "arm64ec", "i686", "x86_64"]
    }

    func configure(source: URL, in folder: URL) throws {
        if target.arch == .arm64 { return try configureArm64(source: source, in: folder) }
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
