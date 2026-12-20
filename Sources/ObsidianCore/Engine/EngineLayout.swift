import Foundation

/// Archive-relative paths are the same during staging and after publication.
package struct EngineLayout: Sendable {
    package let root: URL
    /// Where bin/ and lib/ sit under the root.
    let tree: String
    let loaderPath: String

    package init(root: URL, tree: String = "", loader: String = "lib/wine/x86_64-unix/wine") {
        (self.root, self.tree, loaderPath) = (root, tree, loader)
    }

    package init(root: URL, for descriptor: EngineDescriptor) {
        self.init(root: root, tree: descriptor.tree, loader: descriptor.loader)
    }

    private var base: URL { tree.isEmpty ? root : root.appending(path: tree) }
    package var wine: URL { base.appending(path: "bin/wine") }
    package var server: URL { base.appending(path: "bin/wineserver") }
    package var libraries: URL { base.appending(path: "lib/wine") }
    package var loader: URL { root.appending(path: loaderPath) }
    var stamp: URL { root.appending(path: ".eng-source") }
}
