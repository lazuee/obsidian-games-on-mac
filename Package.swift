// swift-tools-version: 6.2
import PackageDescription

// This manifest is the whole build. `swift run ogbuild app` compiles the
// ObsidianGames and ogctl products and assembles them into the app bundle.
let package = Package(
    name: "ObsidianGames",
    platforms: [.macOS(.v15)],
    products: [
        // The product names are the executable names inside the bundle.
        .executable(name: "ObsidianGames", targets: ["ObsidianGames"]),
        .executable(name: "ogctl", targets: ["ObsidianControl"]),
        .executable(name: "ObsidianHelper", targets: ["ObsidianHelper"]),
        .executable(name: "ogbuild", targets: ["ObsidianBuild"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        // A release build is the shipped app: it must never look for a checkout.
        // Run ogctl and ogbuild from the checkout as debug builds (`swift run`).
        .target(name: "ObsidianCore",
                swiftSettings: [.define("OG_DISTRIBUTION", .when(configuration: .release))]),
        // SwiftUI shared by the app and the helper app.
        .target(name: "ObsidianUI", dependencies: ["ObsidianCore"]),
        // ogbuild compiles the icons with actool; they are not SwiftPM resources.
        .executableTarget(name: "ObsidianGames", dependencies: ["ObsidianCore", "ObsidianUI"], exclude: ["Resources"]),
        // ogbuild nests it in Contents/Helpers and embeds Sparkle.framework in the app's Contents/Frameworks.
        .executableTarget(name: "ObsidianHelper",
                          dependencies: ["ObsidianCore", "ObsidianUI", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker",
                                                         "@executable_path/../../../../Frameworks"])]),
        .executableTarget(name: "ObsidianControl", dependencies: ["ObsidianCore"]),
        .executableTarget(name: "ObsidianBuild", dependencies: ["ObsidianCore"]),
        .testTarget(name: "ObsidianCoreTests", dependencies: ["ObsidianCore"]),
        .testTarget(name: "ObsidianBuildTests", dependencies: ["ObsidianBuild", "ObsidianCore"]),
    ]
)
