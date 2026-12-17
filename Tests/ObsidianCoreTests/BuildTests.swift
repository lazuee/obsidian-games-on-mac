import Foundation
import Testing
@testable import ObsidianCore

extension Build {
    /// A release whose app sits under `root`, so nothing comes from the test process.
    static func release(in root: URL, checkout: Bool = false, environment: [String: String] = [:]) -> Build {
        let app = root.appending(path: "Obsidian Games.app/Contents")
        let source = app.appending(path: "Resources")
        return Build(checkout: checkout, source: source, prebuilt: source.appending(path: "prebuilt"),
                     patches: source.appending(path: "patches"), tool: app.appending(path: "MacOS/ogctl"),
                     version: "1.2.3", buildNumber: "1.2.3", installedApp: root.appending(path: "Installed.app"),
                     environment: environment)
    }
}
