import Foundation
import ObsidianCore

extension ComponentBuilder {
    private static let rust = "1.100.0"
    private static let xwin = "0.10.0"
    private static let crt = "14.44.17.14"
    private static let sdkVersion = "10.0.26100"
    private static let windows = ["i686-pc-windows-msvc", "x86_64-pc-windows-msvc"]
    private static let darwin = "x86_64-apple-darwin"
    private var sdkRoot: URL { work.appending(path: "xwin") }

    func checkLicense() throws -> Bool {
        if sdkRoot.appending(path: "crt/lib/x86/msvcrt.lib").regularFile,
           sdkRoot.appending(path: "sdk/lib/um/x86_64/kernel32.lib").regularFile { return true }
        guard Paths.env["MTLD3D_ACCEPT_MSVC_LICENSE"] == "1" else {
            throw Failure("The PE build needs the MSVC CRT and Windows SDK. Set MTLD3D_ACCEPT_MSVC_LICENSE=1 to accept Microsoft's license and download them with xwin.")
        }
        return false
    }

    private func prepareRust() throws {
        let flags = ["list", "--installed", "--toolchain", Self.rust]
        let installed = (try? tools.output("rustup", ["target"] + flags)) ?? ""
        let components = (try? tools.output("rustup", ["component"] + flags)) ?? ""
        let targets = Self.windows + [Self.darwin]
        if !targets.allSatisfy({ installed.split(separator: "\n").contains(Substring($0)) }) ||
            !components.split(separator: "\n").contains(where: { $0.hasPrefix("llvm-tools") }) {
            try tools.run("rustup", ["toolchain", "install", Self.rust, "--profile", "minimal", "--component", "llvm-tools"]
                          + targets.map { "--target=\($0)" })
        }
        if try checkLicense() { return }
        let tool = work.appending(path: "xwin-tool")
        let xwin = tool.appending(path: "bin/xwin")
        if !xwin.executable {
            try tools.run("cargo", ["+\(Self.rust)", "install", "--locked", "xwin@\(Self.xwin)", "--root", tool.path])
        }
        try Files.stage(sdkRoot) { stage in
            let cache = stage.parent.appending(path: "cache")
            try tools.run(xwin.path, ["--accept-license", "--arch", "x86,x86_64", "--crt-version", Self.crt,
                                      "--sdk-version", Self.sdkVersion, "--cache-dir", cache.path, "splat", "--output", stage.path])
        }
    }

    mutating func buildRenderer(perf: Bool) throws {
        try prepareRust()
        let tree = work.appending(path: "src-build")
        try clone(tree, patched: true)
        let config = tree.appending(path: "windows/.cargo/config.toml")
        let text = try String(contentsOf: config, encoding: .utf8)
        guard text.contains("/opt/xwin") else { throw Failure("Missing SDK path in \(config.path).") }
        try Files.write(text.replacingOccurrences(of: "/opt/xwin", with: sdkRoot.path), to: config)

        tools.environment["PATH"] = mingw.path + ":" + (Paths.env["PATH"] ?? "/usr/bin:/bin")
        tools.environment["WINE_SDK"] = engine.root.path
        tools.environment["CFLAGS"] = "-DNDEBUG"
        tools.environment["CXXFLAGS"] = "-DNDEBUG"
        tools.environment["MTLD3D_PERF"] = perf ? "1" : nil
        let common = ["--profile", "production", "--target"]
        for target in Self.windows {
            try tools.run("cargo", ["+\(Self.rust)", "build"] + common + [target], in: tree.appending(path: "windows"),
                          log: work.appending(path: "build-\(target).log"))
        }
        try tools.run("cargo", ["+\(Self.rust)", "rustc"] + common + [Self.darwin, "-p", "mtld3d-unix",
            "--crate-type", "cdylib", "--", "-C", "link-arg=-Wl,-install_name,@rpath/mtld3d.so"],
            in: tree.appending(path: "unix"), log: work.appending(path: "build-unix.log"))

        let output = work.appending(path: "stage")
        try Files.stage(output) { stage in
            for file in component.outputs {
                let dest = stage.appending(path: self.output(file))
                if file.mode == 0o755 {
                    let library = tree.appending(path: "unix/target/\(Self.darwin)/production/libmtld3d_unix.dylib")
                    try Files.copy(library, to: dest, mode: file.mode)
                } else {
                    let target = file.source.contains("/i386-") ? Self.windows[0] : Self.windows[1]
                    let input = tree.appending(path: "windows/target/\(target)/production/\(dest.lastPathComponent)")
                    try Files.copy(input, to: dest)
                    try tools.run(engine.root.appending(path: "bin/winebuild").path, ["--builtin", dest.path])
                }
            }
            try checkRenderer(stage)
        }
        guard !perf else {
            print("Perf build staged in \(output.path) (not published).")
            return
        }
        let version = "\(EngineDescriptor.current.renderer)\n\(component.archive.provenance)\nbuilt with Rust \(Self.rust), production profile\n"
        try publish(version: version) { stage in
            for file in component.outputs {
                let dest = stage.appending(path: self.output(file))
                try Files.copy(output.appending(path: self.output(file)), to: dest, mode: file.mode)
                if file.mode == 0o755 { try tools.run("codesign", ["--force", "--sign", "-", dest.path]) }
            }
        }
        let digest = try Files.sha256(destination.appending(path: "SHA256SUMS"))
        if digest != EngineDescriptor.current.rendererHash {
            throw Failure("Set rendererHash to \(digest) in Sources/ObsidianCore/Engine/CrossOver.swift.")
        }
    }

    private func checkRenderer(_ stage: URL) throws {
        let root = try tools.output("rustc", ["+\(Self.rust)", "--print", "sysroot"])
        let rustlib = URL(filePath: root).appending(path: "lib/rustlib")
        let hosts = try Files.fm.contentsOfDirectory(at: rustlib, includingPropertiesForKeys: nil)
        guard let reader = hosts.map({ $0.appending(path: "bin/llvm-readobj") }).first(where: \.executable) else {
            throw Failure("No llvm-readobj in Rust \(Self.rust).")
        }
        for file in component.outputs {
            let dest = stage.appending(path: output(file))
            let assertions: Bool
            if file.mode == 0o755 {
                assertions = try tools.output("nm", ["-u", dest.path]).contains(/(?m)^_+assert_rtn$/)
            } else {
                if dest.lastPathComponent == "d3d9.dll" {
                    let exports = try tools.output(reader.path, ["--coff-exports", dest.path])
                    guard exports.contains(/(?m)Name: _?Direct3DCreate9(@4)?$/) else {
                        throw Failure("Missing Direct3DCreate9 in \(dest.path).")
                    }
                }
                assertions = try tools.output(reader.path, ["--coff-imports", dest.path]).contains(/Symbol: _w?assert \(/)
            }
            guard !assertions else { throw Failure("\(dest.path) imports the C assertion handler.") }
        }
    }

    func rendererChecksums(_ stage: URL) throws {
        let files = ["LICENSE", "VERSION"] + component.outputs.map(output).sorted()
        let text = try files.map { "\(try Files.sha256(stage.appending(path: $0)))  \($0)\n" }.joined()
        try Files.write(text, to: stage.appending(path: "SHA256SUMS"))
    }
}
