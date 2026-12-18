import Foundation
import Testing
@testable import ObsidianBuild
@testable import ObsidianCore

private let wine = Set(WineBuild.components)

@Test func theRendererIsNotAWineComponent() {
    #expect(!wine.contains(.mtld3d))
    #expect(wine.count == Component.allCases.count - 1)
}

@Test func aPatchRebuildsOnlyItsComponent() {
    #expect(WineBuild.affected(by: ["patches/030-ntdll-dualstack-ipv4-options.patch"]) == [.ntdll])
    #expect(WineBuild.affected(by: ["patches/032-winecoreaudio-io-buffer.patch", "patches/007-winemac-x.patch"])
            == [.winecoreaudio, .winemac])
    // A rename shows up as both paths, so both components rebuild.
    #expect(WineBuild.affected(by: ["patches/010-user32-a.patch", "patches/010-win32u-a.patch"]) == [.user32, .win32u])
    // The renderer has its own workflow, and other files under patches are not patches.
    #expect(WineBuild.affected(by: ["patches/033-mtld3d-vb-diff-upload.patch", "patches/README.md",
                                    "patches/12-ntdll-unpadded.diff", "patches/x-ntdll-y.patch"]).isEmpty)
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
        "README.md", "scripts/bundle-command.sh", "prebuilt/ntdll/ntdll.so",
        "Sources/ObsidianBuild/CI/WineBuild.swift", "Sources/ObsidianBuild/Packaging/Appcast.swift",
        "Sources/ObsidianBuild/Components/RendererBuilder.swift", "Sources/ObsidianGames/Runner.swift",
        "Sources/ObsidianCore/Installation/Setup.swift", "Tests/ObsidianBuildTests/WineBuildTests.swift",
    ]).isEmpty)
}

@Test func theWorkflowInputNamesWineComponents() throws {
    #expect(try WineBuild.requested("").isEmpty)
    #expect(try WineBuild.requested(" ntdll\twinemac \n") == [.ntdll, .winemac])
    #expect(try WineBuild.requested("ntdll all") == wine)
    for name in ["mtld3d", "NTDLL", "wine"] {
        let error = #expect(throws: Failure.self) { try WineBuild.requested("ntdll \(name)") }
        #expect(error?.errorDescription == "Not a Wine component: \(name).")
    }
}
