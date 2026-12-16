import Foundation

/// Archive-relative paths are the same during staging and after publication.
package struct EngineLayout: Sendable {
    package let root: URL
    package init(root: URL) { self.root = root }

    package var wine: URL { root.appending(path: "bin/wine") }
    package var server: URL { root.appending(path: "bin/wineserver") }
    package var libraries: URL { root.appending(path: "lib/wine") }
    package var loader: URL { libraries.appending(path: "x86_64-unix/wine") }
    var stamp: URL { root.appending(path: ".eng-source") }
}
