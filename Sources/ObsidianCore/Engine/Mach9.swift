import Foundation

// athei/mach9's native ARM64 Wine, which runs x86 code with FEX. Its loader
// is Developer ID signed with a provisioning profile, so it is used as shipped.
extension EngineDescriptor {
    /// The last mach9 release that runs on macOS 26; it needs 26.4.
    package static let mach9v040 = EngineDescriptor(
        name: "mach9-0.4.0",
        title: "Mach9 0.4.0 (Wine 11.21, ARM64)",
        sha256: "3b81aac9b93d5652872673b400769ec525f3bc2f1f7e2ec82c9f851d0a0db05d",
        loaderHash: "1feebbe2764cc3c759d7a7bf90a44235bef5d0a61488882836e980418e797b49",
        layout: "1",
        renderer: nil,
        rendererHash: nil,
        legacyConfig: "",
        url: URL(string: "https://github.com/athei/mach9/releases/download/v0.4.0/wine-v0.4.0-macos-arm64.tar.xz")!,
        alternate: URL(string: "https://api.github.com/repos/athei/mach9/releases/assets/758011620")!,
        bytes: 131698496,
        // The originals in the archive. win32u's PE sides and wow64win carry
        // NtUserGetWindowBand's syscall, which x86 code reaches through them.
        files: [
            Patch(source: "ntdll/ntdll.so", target: "aarch64-unix/ntdll.so",
                  mode: 0o755, stock: "2b7972a767126f85557915383a3c33ffaaac265441a4141d25267826176c8f11"),
            Patch(source: "win32u/win32u.so", target: "aarch64-unix/win32u.so",
                  mode: 0o755, stock: "1ac94b076bd2d60e41a34af3dcb138218c29389020a7d0192ffdd45413293b0c"),
            Patch(source: "win32u/aarch64-windows/win32u.dll", target: "aarch64-windows/win32u.dll",
                  mode: 0o644, stock: "247219ee6e1992ae81afcdbc81d174655869cb2a65569706adece64558497cff"),
            Patch(source: "win32u/i386-windows/win32u.dll", target: "i386-windows/win32u.dll",
                  mode: 0o644, stock: "d3b6ee415492c5979940de0d43bf06dfda46a2f8428c9f1ea516f3afd0fa25dd"),
            Patch(source: "win32u/aarch64-windows/wow64win.dll", target: "aarch64-windows/wow64win.dll",
                  mode: 0o644, stock: "40feecf20ab8c5829dcadac6e7e0ea82bda10efe9c3b06f54f4ff6b3e45143aa"),
            Patch(source: "winemac/aarch64-windows/winemac.drv", target: "aarch64-windows/winemac.drv",
                  mode: 0o644, stock: "f9796a983f0ecdf069220c475f6a6fa9472d3d9b4a4d77a4e6624fd1cb70689b"),
            Patch(source: "winemac/i386-windows/winemac.drv", target: "i386-windows/winemac.drv",
                  mode: 0o644, stock: "b24ad00d8c51ccc24a5219363d9594514cf24c8ffcc851b47ad0ba9fbc68f920"),
            Patch(source: "winemac/winemac.so", target: "aarch64-unix/winemac.so",
                  mode: 0o755, stock: "19c5ff04d31d2b5016b30bcba7b0793ab2805fb14c5aeaf9939498fe2d980f76"),
            Patch(source: "user32/aarch64-windows/user32.dll", target: "aarch64-windows/user32.dll",
                  mode: 0o644, stock: "dfd4ca8f3a5adb179c593e1bda73aa4501ad1819caa4fcf4705ed9ca2924914f"),
            Patch(source: "user32/i386-windows/user32.dll", target: "i386-windows/user32.dll",
                  mode: 0o644, stock: "3761a8472b19f8162047103cc978e747614d6a83c051841e87a00273b037ac2a"),
            Patch(source: "d3dcompiler/aarch64-windows/d3dcompiler_47.dll", target: "aarch64-windows/d3dcompiler_47.dll",
                  mode: 0o644, stock: "4a81598904ba34b1ce5998e058b53c8b4a9f5beb7ef507214d70f257992c5eea"),
            Patch(source: "d3dcompiler/i386-windows/d3dcompiler_47.dll", target: "i386-windows/d3dcompiler_47.dll",
                  mode: 0o644, stock: "5870142ab084cc5aff804f787f9c77a907a73b94482fdd644ddbe96b784dec41"),
            Patch(source: "winecoreaudio/winecoreaudio.so", target: "aarch64-unix/winecoreaudio.so",
                  mode: 0o755, stock: "5ff8f2ca61ee912d310f4ee126c174409cc57adb014ac2c77d96b67c17462149"),
        ],
        legacy: [:],
        id: "mach9v040", arch: .arm64, systems: MacOSRange(from: MacOS(26, 4), lastMajor: 26),
        loader: "lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine", folder: "mach9v4",
        // 0.4.0 names only its Wine branch; its ntdll.so names the commit
        // (wine-11.21-54-g501796b0ed).
        wineSource: SourceArchive(repo: "athei/wine", commit: "501796b0ed15759127c2a5f415d31570cdee34f3",
                                  hash: "64eb9d557ddc1f017517bea16a854717ea60515d3f8a5b89e410a05d0f916e29",
                                  version: "Wine version 11.21"),
        experimentalWarning: "The launcher opened in testing, but AlphaGuard blocked the game.")

    /// mach9 0.8 and later need macOS 27. Wine sits inside the signed loader bundle.
    package static let mach9v081 = EngineDescriptor(
        name: "mach9-0.8.1",
        title: "Mach9 0.8.1 (Wine 12.0-rc2, ARM64)",
        sha256: "8919bf14223fe977c82be975122d651f3c5d4e9508d28d2f9ad1a7598b933a25",
        loaderHash: "6270944caa25b1c4f286764a28d33a53d1622398c88b501fad99f8b534699521",
        layout: "1",
        renderer: nil,
        rendererHash: nil,
        legacyConfig: "",
        url: URL(string: "https://github.com/athei/mach9/releases/download/v0.8.1/wine-v0.8.1-macos-arm64.tar.xz")!,
        alternate: URL(string: "https://api.github.com/repos/athei/mach9/releases/assets/892388587")!,
        bytes: 114815804,
        files: [],
        legacy: [:],
        id: "mach9v081", arch: .arm64, systems: MacOSRange(from: MacOS(27, 0)),
        tree: "wine.app/Contents/SharedSupport/wine", loader: "wine.app/Contents/MacOS/wine", folder: "mach9v8",
        // The release's sources.txt.
        wineSource: SourceArchive(repo: "athei/wine", commit: "ba2c1c0c41e0c9d615c69dd25456b592c42849b7",
                                  hash: "61ba957ff225d06771f4df6f9c049e6979bfc64b1d1926a3fd07ce8500ee40c3",
                                  version: "Wine version 12.0-rc2"),
        experimentalWarning: "Gameplay on macOS 27 hasn’t been verified.")
}
