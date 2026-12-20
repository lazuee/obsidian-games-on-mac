import Foundation
import Testing
@testable import ObsidianBuild
@testable import ObsidianCore

private let wine = Set(WineBuild.targets)
private func cx(_ component: Component) -> BuildTarget { BuildTarget(.cx26v030, component) }
private func m4(_ component: Component) -> BuildTarget { BuildTarget(.mach9v040, component) }

@Test func theRendererIsNotAWineComponent() {
    #expect(!wine.contains(cx(.mtld3d)))
    // mach9 already has advapi32's and ws2_32's fixes; mach9v8 carries no patches yet.
    let mach9: [Component] = [.ntdll, .win32u, .winemac, .user32, .d3dcompiler, .winecoreaudio]
    #expect(wine == Set(Component.allCases.filter { $0 != .mtld3d }.map(cx) + mach9.map(m4)))
}

@Test func targetsNameTheEngineFolder() {
    #expect(cx(.ws2_32).name == "cx26/ws2_32" && cx(.ws2_32).artifact == "cx26-ws2_32")
    #expect(BuildTarget("cx26/ntdll") == cx(.ntdll) && BuildTarget("cx26v030/ntdll") == cx(.ntdll))
    #expect(BuildTarget("ntdll") == nil && BuildTarget("nope/ntdll") == nil && BuildTarget("cx26/nope") == nil)
}

@Test func aPatchRebuildsOnlyItsComponent() {
    #expect(WineBuild.affected(by: ["patches/cx26/030-ntdll-dualstack-ipv4-options.patch"]) == [cx(.ntdll)])
    #expect(WineBuild.affected(by: ["patches/mach9v4/030-ntdll-dualstack-ipv4-options.patch"]) == [m4(.ntdll)])
    #expect(WineBuild.affected(by: ["patches/cx26/032-winecoreaudio-io-buffer.patch", "patches/cx26/007-winemac-x.patch"])
            == [cx(.winecoreaudio), cx(.winemac)])
    // A rename shows up as both paths, so both components rebuild.
    #expect(WineBuild.affected(by: ["patches/cx26/010-user32-a.patch", "patches/cx26/010-win32u-a.patch"])
            == [cx(.user32), cx(.win32u)])
    // The renderer has its own workflow, other files under patches are not patches,
    // and an engine without that component builds nothing.
    #expect(WineBuild.affected(by: ["patches/cx26/033-mtld3d-vb-diff-upload.patch", "patches/cx26/README.md",
                                    "patches/cx26/12-ntdll-unpadded.diff", "patches/cx26/x-ntdll-y.patch",
                                    "patches/030-ntdll-old-layout.patch", "patches/mach9v4/014-advapi32-port.patch",
                                    "patches/mach9v8/001-ntdll-port.patch"]).isEmpty)
}

@Test func whatEveryBuildSharesRebuildsEverything() {
    for path in ["Package.swift", "Sources/ObsidianBuild/Components/ComponentBuilder.swift",
                 "Sources/ObsidianBuild/Components/WineToolchain.swift", "Sources/ObsidianCore/Environment/Paths.swift",
                 "Sources/ObsidianCore/Shortcuts/BundleInfo.swift", "Sources/ObsidianCore/Engine/Prebuilt.swift",
                 "Sources/ObsidianCore/Support/Files.swift"] {
        #expect(WineBuild.affected(by: ["README.md", path]) == wine, "\(path)")
    }
}

@Test func filesNoWineBuildReadsRebuildNothing() {
    #expect(WineBuild.affected(by: [
        "README.md", "scripts/bundle-command.sh", "prebuilt/cx26/ntdll/ntdll.so",
        "Sources/ObsidianBuild/CI/WineBuild.swift", "Sources/ObsidianBuild/Packaging/Appcast.swift",
        "Sources/ObsidianBuild/Components/RendererBuilder.swift", "Sources/ObsidianGames/Runner.swift",
        "Sources/ObsidianCore/Installation/Setup.swift", "Tests/ObsidianBuildTests/WineBuildTests.swift",
    ]).isEmpty)
}

@Test func theWorkflowInputNamesWineComponents() throws {
    #expect(try WineBuild.requested("").isEmpty)
    #expect(try WineBuild.requested(" ntdll\tcx26/winemac \n") == [cx(.ntdll), m4(.ntdll), cx(.winemac)])
    #expect(try WineBuild.requested("mach9v4/win32u") == [m4(.win32u)])
    #expect(try WineBuild.requested("ntdll all") == wine)
    for name in ["mtld3d", "NTDLL", "wine", "cx26/mtld3d", "mach9v4/ws2_32", "mach9v8/ntdll"] {
        let error = #expect(throws: Failure.self) { try WineBuild.requested("ntdll \(name)") }
        #expect(error?.errorDescription == "Not a Wine component: \(name).")
    }
}
