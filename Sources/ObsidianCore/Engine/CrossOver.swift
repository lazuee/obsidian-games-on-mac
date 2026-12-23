import Foundation

// Every pin of the engine: its archive, the files the patches replace, and the sources those are
// built from. The app and its helpers compile the same ones. ogbuild's own pins are in Pins.swift.
extension EngineDescriptor {
    package static let current = EngineDescriptor(
        name: "cx-26.3.0-8",
        title: "CrossOver 26.3 (Wine 11.0)",
        sha256: "1976c3310a1f8be2f8e9a46fcb524f77b4316df3d281d94af2c8542bef60456d",
        loaderHash: "2100dea802b2c560ba5d719c20ba1fcc1c8a09daf66580a4da6dd48e552d5a05",
        layout: "2",
        renderer: "v0.15.5",
        rendererHash: "93e47d024938ca4d35ef96745aee1856270ad8c5ffcc13d79c7734b51bd7302b",
        legacyConfig: "68bc7bdc7b03c39fa70a9a889a84ce2b5beca2e746381f20dc2542bffc31645a",
        url: URL(string: "https://github.com/jdrly/wine-engine/releases/download/cx-26.3.0-8/wine-cx-26.3.0-8-macos-x86_64.tar.xz")!,
        // The GitHub API serves the same mirrored asset.
        alternate: URL(string: "https://api.github.com/repos/jdrly/wine-engine/releases/assets/734819803")!,
        bytes: 234978748,
        // PE drivers must be installed with their Unix side. These hashes
        // are the originals in the archive, not the replacement binaries.
        files: [
            Patch(source: "mtld3d/x86_64-windows/d3d9.dll", target: "d3d9/mtld3d/x86_64-windows/d3d9.dll",
                  mode: 0o644, stock: "3cc60045f242761d5d1c5866b81c02a102bba87ab93891518e6cac1d6343b979"),
            Patch(source: "mtld3d/i386-windows/d3d9.dll", target: "d3d9/mtld3d/i386-windows/d3d9.dll",
                  mode: 0o644, stock: "dc52583e34f5191f4a3a9ce55b386c4b1cac55abc5c8a6f517d11b757929266e"),
            Patch(source: "mtld3d/x86_64-windows/mtld3d.dll", target: "d3d9/mtld3d/x86_64-windows/mtld3d.dll",
                  mode: 0o644, stock: "463aa8fe28d3252c6cb26238eaeb52f2a60789f18772aba8cb82465ab9cc2660"),
            Patch(source: "mtld3d/i386-windows/mtld3d.dll", target: "d3d9/mtld3d/i386-windows/mtld3d.dll",
                  mode: 0o644, stock: "f1252fff1cf4a1d3aab4f328027ec2a8386a1ae081415b8d36e36a84e62df019"),
            Patch(source: "mtld3d/x86_64-unix/mtld3d.so", target: "d3d9/mtld3d/x86_64-unix/mtld3d.so",
                  mode: 0o755, stock: "8c3e5064f19795b5edb63449dfe6d1a7dbb1bad870ae42ae7d75cbd1b7cc95be"),
            Patch(source: "ntdll/ntdll.so", target: "x86_64-unix/ntdll.so",
                  mode: 0o755, stock: "f1ca0f092c9435299bb06f2e6e9c92b52b4b0ab5016a42c1a4ce01ccc18c9f4a"),
            Patch(source: "win32u/win32u.so", target: "x86_64-unix/win32u.so",
                  mode: 0o755, stock: "3f58b3fdd196fc6e04211a5009fe3ab078b435e2915641d237c084f737e09837"),
            Patch(source: "winemac/x86_64-windows/winemac.drv", target: "x86_64-windows/winemac.drv",
                  mode: 0o644, stock: "eff4337246760e5752fe4bd19d729c860e8be0763f73f8787bb6543fcee9b43d"),
            Patch(source: "winemac/i386-windows/winemac.drv", target: "i386-windows/winemac.drv",
                  mode: 0o644, stock: "2de18f69739238fa5c6e1c4e9def2c153a7d96dd8502019d39778dc47a103054"),
            Patch(source: "winemac/winemac.so", target: "x86_64-unix/winemac.so",
                  mode: 0o755, stock: "e0ed7ac7405c21ae5644370aec778ff333c8ef6c27e45e6dd739ee83ad422001"),
            Patch(source: "advapi32/x86_64-windows/advapi32.dll", target: "x86_64-windows/advapi32.dll",
                  mode: 0o644, stock: "8aba9381d3504bab11deb46a245936e330154c2cdd9a5f457ab7ce14bc803fe1"),
            Patch(source: "advapi32/i386-windows/advapi32.dll", target: "i386-windows/advapi32.dll",
                  mode: 0o644, stock: "89b3d93fbeabcd338650267aa1875b9221843802242c7d5045248dd1263fcc1f"),
            Patch(source: "user32/x86_64-windows/user32.dll", target: "x86_64-windows/user32.dll",
                  mode: 0o644, stock: "efdcc694e55bea0746ac10e851d6a3b27d7a24862e432cd6c2cabb2a0477d969"),
            Patch(source: "user32/i386-windows/user32.dll", target: "i386-windows/user32.dll",
                  mode: 0o644, stock: "4d1df3b381edebd9a1038cad4a9da915b004dd878132561f5d39f501e402c3bd"),
            // Only the 64-bit game needs this one, and each copy is several megabytes.
            Patch(source: "shell32/x86_64-windows/shell32.dll", target: "x86_64-windows/shell32.dll",
                  mode: 0o644, stock: "6f7ed37cf7f7c92700277eb23ca9b6b9f23352201e5303f06cca2b58b97da023"),
            Patch(source: "d3dcompiler/x86_64-windows/d3dcompiler_47.dll", target: "x86_64-windows/d3dcompiler_47.dll",
                  mode: 0o644, stock: "e58f2ec9e2796978724cd262537369b55471beb64d41ba294f20809cce8746ba"),
            Patch(source: "d3dcompiler/i386-windows/d3dcompiler_47.dll", target: "i386-windows/d3dcompiler_47.dll",
                  mode: 0o644, stock: "78c5dd004e02140d9f8ca05778dd10b7b55cda99b66c7873e85c0e91e068bdff"),
            Patch(source: "ws2_32/x86_64-windows/ws2_32.dll", target: "x86_64-windows/ws2_32.dll",
                  mode: 0o644, stock: "5e527a18ab2c314ab7ea2b0f34e579bac42c3027a6f4b223874ee982bdf9fc88"),
            Patch(source: "ws2_32/i386-windows/ws2_32.dll", target: "i386-windows/ws2_32.dll",
                  mode: 0o644, stock: "215f368aac78ad5a33a045995868fcdd8584307aad506217bc106427f20186ae"),
            Patch(source: "winecoreaudio/winecoreaudio.so", target: "x86_64-unix/winecoreaudio.so",
                  mode: 0o755, stock: "ddbfdded179fa09c15e38f245d1d5b71b5089231d0a4798fc040d4cf3c80d9ee"),
        ],
        // Only these two previously shipped overrides can be restored in place.
        legacy: [
            "d3d9.dll": [
                "4331fcdbd3fe850e2986c090d5d698b5b8211d67b7dcd4002d4c9e1bd208d33b",
                "d2eaa59c9f8ed5452eca1badfb0a535253a55aec4b13547c280aefe2d18912ed",
            ],
            "winemetal.dll": [
                "60c7c54d7bc39e5afdaee983b16c2471ce9605e74e2e8d25edfd373ccc79e860",
                "4604174e0ae30f8f4dd8aca2cc362e7c7d54d971fd1a3e2edb5fe94ba2b624db",
            ],
        ])
}

extension SourceArchive {
    package static let wine = Self(repo: "athei/wine", commit: "d23b39774528237cafe49f9a073286f854b779c0",
                                   hash: "7002111d61bbf28e88cc2504080747d27d074907a7e278f6c78cf6cefe09746e")
    package static let renderer = Self(repo: "athei/mtld3d", commit: "3cbdd7f7b0ec8401db5d308b37a447b8ca8fe214",
                                       hash: "d8bca5b9acf1d0e0fad042b8fd05617ead3f6ea3b0542bad707486f40c0f73b0")
}
