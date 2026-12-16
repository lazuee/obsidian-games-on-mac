import Foundation
import Testing
@testable import ObsidianCore

/// Every test works in its own temporary directory.
private func scratch(_ body: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try root.makeDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try body(root.resolvingSymlinksInPath())
}

private func read(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

@Test func stageReplacesADirectoryWhole() throws {
    try scratch { root in
        let dest = root.appending(path: "dest")
        try Files.write("old", to: dest.appending(path: "old.txt"))
        try Files.stage(dest) { try Files.write("new", to: $0.appending(path: "new.txt")) }
        #expect(try read(dest.appending(path: "new.txt")) == "new")
        #expect(!dest.appending(path: "old.txt").exists)
        // No staging folders are left beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["dest"])
    }
}

@Test func stageLeavesTheOriginalWhenPopulateFails() throws {
    try scratch { root in
        let dest = root.appending(path: "dest")
        try Files.write("keep", to: dest.appending(path: "file.txt"))
        #expect(throws: Failure.self) {
            try Files.stage(dest) { _ in throw Failure("boom") }
        }
        #expect(try read(dest.appending(path: "file.txt")) == "keep")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["dest"])
    }
}

@Test func stageClonesBeforePopulating() throws {
    try scratch { root in
        let dest = root.appending(path: "dest")
        try Files.write("a", to: dest.appending(path: "a.txt"))
        try Files.stage(dest, cloning: dest) { try Files.write("b", to: $0.appending(path: "b.txt")) }
        #expect(try read(dest.appending(path: "a.txt")) == "a")
        #expect(try read(dest.appending(path: "b.txt")) == "b")
    }
}

@Test func stageRefusesASymlink() throws {
    try scratch { root in
        let real = root.appending(path: "real")
        try Files.write("data", to: real.appending(path: "file.txt"))
        let link = root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: Failure.self) { try Files.stage(link) { _ in } }
        #expect(try read(real.appending(path: "file.txt")) == "data")
    }
}

@Test func stageRecoversAnInterruptedSwap() throws {
    try scratch { root in
        let dest = root.appending(path: "dest")
        try Files.write("backup", to: Files.previous(dest).appending(path: "file.txt"))
        try Files.stage(dest, cloning: dest) { _ in }
        #expect(try read(dest.appending(path: "file.txt")) == "backup")
    }
}

@Test func publishNewDirectoryNeverDisplacesAnExistingOne() throws {
    try scratch { root in
        let dest = root.appending(path: "dest")
        try Files.publishNewDirectory(dest) { try Files.write("1", to: $0.appending(path: "f")) }
        #expect(try read(dest.appending(path: "f")) == "1")
        #expect(throws: Failure.self) {
            try Files.publishNewDirectory(dest) { try Files.write("2", to: $0.appending(path: "f")) }
        }
        #expect(try read(dest.appending(path: "f")) == "1")
    }
}

@Test func requireOutsideRejectsNestedPaths() throws {
    try scratch { root in
        let bottle = root.appending(path: "bottle")
        try bottle.makeDirectory()
        #expect(throws: Failure.self) { try Files.requireOutside(bottle.appending(path: "a/b"), of: bottle) }
        try Files.requireOutside(root.appending(path: "elsewhere"), of: bottle)
    }
}

@Test func writeReplacesAFileAtomically() throws {
    try scratch { root in
        let file = root.appending(path: "dir/file.txt")
        try Files.write("one", to: file)
        try Files.write("two", to: file)
        #expect(try read(file) == "two")
        #expect(file.permissions == 0o644)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.parent.path) == ["file.txt"])
    }
}
