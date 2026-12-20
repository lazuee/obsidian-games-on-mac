import Foundation
import Testing
@testable import ObsidianCore

private let made = "MZ OBSIDIAN SOFTWARE DEVELOPMENT"

/// A temporary home whose Downloads holds the setup's folder, with these spans.
private func withDownload(setup: String = made, spans: [Int] = [1, 2],
                          _ body: (Locations, URL) throws -> Void) throws {
    let scratch = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try scratch.makeDirectory()
    defer { try? FileManager.default.removeItem(at: scratch) }
    let locations = Locations(environment: [:], home: scratch.resolvingSymlinksInPath(), userCache: nil, engines: .fixed)
    let folder = locations.home.appending(path: "Downloads/ROSOrigin")
    try Files.write(setup, to: folder.appending(path: "ROSOrigin-Full-Setup.exe"))
    for span in spans { try Files.write("span", to: folder.appending(path: "ROSOrigin-Full-Setup-\(span).bin")) }
    try body(locations, folder)
}

private func zip(_ folder: URL) throws -> URL {
    let zip = folder.parent.appending(path: "ros_origin_1.zip")
    try ProcessRunner.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", folder.path, zip.path])
    return zip
}

@Test func theSetupIsAcceptedFromItsFolderItsExeOrItsZip() throws {
    try withDownload { _, folder in
        #expect(Setup.problem(folder) == nil)
        #expect(Setup.problem(folder.appending(path: "ROSOrigin-Full-Setup.exe")) == nil)
        let zipped = try zip(folder)
        #expect(Setup.problem(zipped, minimumZip: 0) == nil)
    }
}

@Test func eachRejectedSetupSaysWhy() throws {
    try withDownload(spans: []) { _, folder in
        #expect(Setup.problem(folder) == "Not the installer: its .bin files are missing. Choose the zip or its whole folder.")
        let zipped = try zip(folder)
        #expect(Setup.problem(zipped, minimumZip: 0) == Setup.problem(folder))
    }
    try withDownload(spans: [1, 3]) { _, folder in
        #expect(Setup.problem(folder) == "Not the installer: ROSOrigin-Full-Setup-2.bin is missing. Extract the zip again.")
    }
    try withDownload(setup: "MZ someone else") { _, folder in
        #expect(Setup.problem(folder) == "Not the installer: it is not made by Obsidian Games.")
    }
    try withDownload { _, folder in
        let other = folder.appending(path: "readme.txt")
        try Files.write("hi", to: other)
        #expect(Setup.problem(other) == "Choose the downloaded zip or ROSOrigin-Full-Setup….exe.")
        let empty = folder.parent.appending(path: "Empty")
        try empty.makeDirectory()
        #expect(Setup.problem(empty)?.hasPrefix("No ROSOrigin-Full-Setup….exe in ") == true)

        let small = try zip(folder)
        #expect(Setup.problem(small)?.hasPrefix("Not the full installer: this zip is 0.0 GB.") == true)
        try FileManager.default.removeItem(at: folder.appending(path: "ROSOrigin-Full-Setup.exe"))
        try FileManager.default.removeItem(at: small)
        let without = try zip(folder)
        #expect(Setup.problem(without, minimumZip: 0) == "Not the installer: there is no setup .exe in it.")
    }
}

@Test func installingRunsTheSetupFromItsZipOnlyAfterTheSameChecks() throws {
    try withDownload { locations, folder in
        let report = Reporter(send: { _ in }, file: locations.log)
        var ran: [String] = []
        let zipped = try zip(folder)
        try Setup.withInstaller(zipped, in: locations, report: report, minimumZip: 0) { setup in
            ran.append(setup.lastPathComponent)
            let text = try String(contentsOf: setup, encoding: .utf8)
            #expect(text == made)
        }
        #expect(ran == ["ROSOrigin-Full-Setup.exe"])
        #expect(throws: Failure.self) {
            try Setup.withInstaller(zipped, in: locations, report: report) { _ in ran.append("small zip") }
        }
        #expect(ran.count == 1)
    }
    try withDownload(setup: "MZ someone else") { locations, folder in
        let report = Reporter(send: { _ in }, file: locations.log)
        for file in [folder, try zip(folder)] {
            let error = #expect(throws: Failure.self) {
                try Setup.withInstaller(file, in: locations, report: report, minimumZip: 0) { _ in
                    Issue.record("Ran a setup Obsidian did not make.")
                }
            }
            #expect(error?.errorDescription == "Not the installer: it is not made by Obsidian Games.")
        }
    }
}

@Test func theNewestDownloadedSetupIsFound() throws {
    try withDownload { locations, folder in
        let downloads = folder.parent
        #expect(Setup.findDownload(in: locations) == nil)
        let older = downloads.appending(path: "ROSOrigin-Full-Setup.exe")
        let newer = downloads.appending(path: "ros_origin_2.zip")
        try Files.write("exe", to: older)
        try Files.write("zip", to: newer)
        try Files.write("other", to: downloads.appending(path: "other.zip"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: older.path)
        #expect(Setup.findDownload(in: locations)?.lastPathComponent == "ros_origin_2.zip")
    }
}
