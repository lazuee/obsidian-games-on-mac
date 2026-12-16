import Foundation

/// Values that every bundle must agree on: `ogbuild app` writes the app's
/// Info.plist from them, and the app writes the game and helper bundles.
package enum BundleInfo {
    package static let appName = "Obsidian Games"
    package static let minimumSystem = "26.0"
    package static let copyright = "Unofficial. Not made, endorsed or supported by Obsidian Games."
    package static let downloadsUsage = "Obsidian Games looks in Downloads for the ROS: Origin installer."
    package static let desktopUsage = "Obsidian Games saves a diagnostic ZIP to your Desktop when you choose Collect Logs."
    package static let microphoneUsage = "Voice chat in ROS: Origin (CCMini) uses the microphone."
}
