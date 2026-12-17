import Foundation

/// The app build this process runs from. Like Locations, it is a value the
/// entry points resolve once, so a test can stand in a release or a checkout
/// without reading the process it runs in.
package struct Build: Sendable {
    /// A debug build run from the repository: its prebuilt files can change
    /// under it, and it has no app resources to mirror into the bottle.
    package let checkout: Bool
    /// The app's resources: a bundle's Contents/Resources, or the checkout.
    package let source: URL
    package let prebuilt: URL
    package let patches: URL
    /// The helper copied into the bottle and the game's Wine apps.
    package let tool: URL
    /// The engine this build installs and patches.
    package let engine: EngineDescriptor
    package let version: String
    package let buildNumber: String
    /// The app the launcher's updater replaces.
    package let installedApp: URL
    /// The environment Wine inherits.
    package let environment: [String: String]
}
