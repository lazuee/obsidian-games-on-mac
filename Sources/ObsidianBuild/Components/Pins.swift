import Foundation
import ObsidianCore

// Every pin of the component builds. The engine's own archive and sources are in
// ObsidianCore/Engine/CrossOver.swift.
extension Archive {
    static let mingw = Self(
        url: URL(string: "https://github.com/mstorsjo/llvm-mingw/releases/download/20261006/llvm-mingw-20261006-ucrt-macos-universal.tar.xz")!,
        hash: "a7a19b11048e89372637d26279cdb7c430ed3cf8c1e224310421312bf986ebf6")
}

extension Component {
    /// Whether it must be built with the engine's own SDK, ComponentBuilder.sdk.
    var usesPinnedSDK: Bool { self == .ntdll || self == .win32u }
}

extension ComponentBuilder {
    /// The SDK the engine was built with.
    static let sdk = "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"

    // The renderer's toolchain. Changing it changes rendererHash in CrossOver.swift too.
    static let rust = "1.100.0"
    static let xwin = "0.10.0"
    static let crt = "14.44.17.14"
    static let windowsSDK = "10.0.26100"
}
