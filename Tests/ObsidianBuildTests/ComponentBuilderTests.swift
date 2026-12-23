import Foundation
import Testing
@testable import ObsidianBuild
@testable import ObsidianCore

@Test func aPatchMustMatchAllOfItsContext() throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let patches = scratch.appending(path: "patches"), work = scratch.appending(path: "work")
    let build = Build(checkout: true, source: scratch, prebuilt: scratch, patches: patches, tool: scratch,
                      engine: .current, version: "1.0.0", buildNumber: "1", installedApp: scratch, environment: [:])
    try Files.write("one\ntwo\nthree\nfour\nfive\nsix\nseven\n", to: work.appending(path: "src-pristine/a.c"))

    func patched(context: String) throws -> String {
        try Files.write("""
            --- a/a.c
            +++ b/a.c
            @@ -1,7 +1,7 @@
             \(context)
             two
             three
            -four
            +patched
             five
             six
             seven

            """, to: patches.appending(path: "001-ntdll-test.patch"))
        let builder = ComponentBuilder(component: .ntdll, work: work, manifest: try Component.ntdll.manifest(patches: patches),
                                       downloads: scratch, build: build)
        let tree = work.appending(path: "src-patched")
        try builder.clone(tree, patched: true)
        return try String(contentsOf: tree.appending(path: "a.c"), encoding: .utf8)
    }

    #expect(try patched(context: "one") == "one\ntwo\nthree\npatched\nfive\nsix\nseven\n")
    // Only the outermost line is stale, which patch accepts by default.
    #expect(throws: Failure.self) { try patched(context: "zero") }
}
