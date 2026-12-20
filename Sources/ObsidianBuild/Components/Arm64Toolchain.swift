import Foundation
import ObsidianCore

// mach9 builds Wine with build-wine.sh: ARM64X PE code (arm64ec paired with
// aarch64) and i386, native arm64 unix code, the macOS 26.4 floor and its
// external libraries loaded from lib/external by @loader_path.
extension ComponentBuilder {
    var deploymentTarget: String { "\(target.systems.from.major).\(target.systems.from.minor)" }
    var usesFreetype: Bool { component == .win32u || target.arch == .arm64 }
    var unixFolder: String { target.arch == .x86_64 ? "x86_64-unix" : "aarch64-unix" }

    private var externals: [String: String] {
        ["freetype": "libfreetype.6.dylib", "vulkan": "libvulkan.1.dylib", "EGL": "libEGL.1.dylib"]
            .mapValues { "@loader_path/../../external/" + $0 }
    }

    func configureArm64(source: URL, in folder: URL) throws {
        // The packages build-wine.sh enables that none of these components
        // needs stay off, so the build needs nothing but Homebrew freetype.
        let disabled = [
            "gnutls", "gstreamer", "sdl", "alsa", "capi", "cups", "dbus", "ffmpeg", "fontconfig", "gettext",
            "gphoto", "gssapi", "hwloc", "inotify", "krb5", "netapi", "oss", "pcap", "pcsclite", "pulse",
            "sane", "udev", "usb", "v4l2", "va", "wayland", "x",
        ]
        let include = try tools.output("brew", ["--prefix", "freetype"]) + "/include/freetype2"
        guard URL(filePath: include + "/ft2build.h").regularFile else { throw Failure("Needs Homebrew freetype.") }
        let reproducible = "-g -O2 -ffile-prefix-map=\(work.path)=/\(name)"
        var flags = ["--host=aarch64-apple-darwin", "--enable-archs=arm64ec,aarch64,i386", "--with-coreaudio",
                     "--with-mingw", "--with-opencl", "--with-freetype", "--with-vulkan", "--with-opengl"]
        flags += disabled.map { "--without-" + $0 }
        flags += ["CC=clang -arch arm64", "CFLAGS=\(reproducible)", "aarch64_CFLAGS=\(reproducible)",
                  "arm64ec_CFLAGS=\(reproducible)", "i386_CFLAGS=\(reproducible)",
                  "FREETYPE_CFLAGS=-I\(include)", "FREETYPE_LIBS=-L\(work.path)/ft-lib -lfreetype",
                  // pipe2 is weak-imported from the SDK and missing below macOS 27.
                  "ac_cv_func_pipe2=no"]
        flags += externals.sorted(by: { $0.key < $1.key }).map { "ac_cv_lib_soname_\($0.key)=\($0.value)" }
        let log = folder.appending(path: "configure.log")
        try tools.run(source.appending(path: "configure").path, flags, in: folder, log: log)
        let header = try String(contentsOf: folder.appending(path: "include/config.h"), encoding: .utf8)
        let lines = Set(header.split(separator: "\n").map(String.init))
        let sonames = externals.map { "#define SONAME_LIB\($0.key.uppercased()) \"\($0.value)\"" }
        guard lines.contains("/* #undef HAVE_PIPE2 */"), sonames.allSatisfy(lines.contains) else {
            throw Failure("The generated config.h does not match the engine. See \(log.path).")
        }
    }
}
