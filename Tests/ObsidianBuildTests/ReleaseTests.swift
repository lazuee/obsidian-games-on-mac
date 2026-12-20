import Foundation
import Testing
@testable import ObsidianBuild
@testable import ObsidianCore

private let signature = String(repeating: "A", count: 86) + "=="

private func feed(notes: String = "Fixes.") throws -> XMLDocument {
    let xml = Appcast.feed(version: "1.2.3", zip: "Obsidian-Games-1.2.3.zip", length: 4096, signature: signature,
                           notes: notes, date: Date(timeIntervalSince1970: 0))
    return try XMLDocument(data: Data(xml.utf8))
}

private func value(_ path: String, in document: XMLDocument) throws -> String? {
    try document.nodes(forXPath: path).first?.stringValue
}

@Test func theAppcastPointsSparkleAtThisReleasesZip() throws {
    let document = try feed()
    let item = "/rss/channel/item"
    #expect(try value("\(item)/title", in: document) == "Obsidian Games 1.2.3")
    // RFC 822 in the build machine's time zone, with its offset.
    let rfc822 = DateFormatter()
    rfc822.locale = Locale(identifier: "en_US_POSIX")
    rfc822.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
    let published = try #require(try value("\(item)/pubDate", in: document))
    #expect(rfc822.date(from: published) == Date(timeIntervalSince1970: 0))
    #expect(try value("\(item)/*[local-name()='version']", in: document) == "1.2.3")
    #expect(try value("\(item)/*[local-name()='shortVersionString']", in: document) == "1.2.3")
    #expect(try value("\(item)/*[local-name()='minimumSystemVersion']", in: document) == BundleInfo.minimumSystem)
    #expect(try value("\(item)/*[local-name()='fullReleaseNotesLink']", in: document)
        == "\(BundleInfo.releasesURL)/tag/v1.2.3")
    let enclosure = try #require(try document.nodes(forXPath: "\(item)/enclosure").first as? XMLElement)
    #expect(enclosure.attribute(forName: "url")?.stringValue
        == "\(BundleInfo.releasesURL)/download/v1.2.3/Obsidian-Games-1.2.3.zip")
    #expect(enclosure.attribute(forName: "length")?.stringValue == "4096")
    #expect(enclosure.attribute(forName: "sparkle:edSignature")?.stringValue == signature)
}

@Test func releaseNotesCannotEndTheirOwnCDATA() throws {
    let notes = "Fixed `a]]>b` and <b>bold</b> & more."
    #expect(try value("/rss/channel/item/description", in: feed(notes: notes)) == notes)
}

@Test func theAppcastOnlySignsThisVersionsZip() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try folder.makeDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let build = Build(checkout: false, source: folder, prebuilt: folder, patches: folder, tool: folder,
                      engines: EngineCatalog(engines: [.cx26v030]), version: "1.2.3", buildNumber: "1.2.3", installedApp: folder, environment: [:])
    for (zip, version) in [("Obsidian-Games-1.2.3.zip", "1.2.4"), ("Other-1.2.3.zip", "1.2.3"), ("Obsidian-Games-v1.zip", "v1")] {
        let error = #expect(throws: Failure.self) {
            try Appcast.create(zip: folder.appending(path: zip), version: version, notes: "", key: "", in: folder, from: build)
        }
        #expect(error?.errorDescription == "Expected the release ZIP of version \(version).")
    }
    #expect(!folder.appending(path: Appcast.name).exists)
}

@Test func releaseZipsKeepTheNameOlderUpdatersRequest() throws {
    #expect(try ReleaseArchive.zipName(version: "1.2.3") == "Obsidian-Games-1.2.3.zip")
    #expect(try ReleaseArchive.zipName(version: "1.2.3", revision: "0123456789abcdef") == "Obsidian-Games-1.2.3-0123456.zip")
    for revision in ["012345", "not-a-sha", String(repeating: "a", count: 65)] {
        #expect(throws: Failure.self) { try ReleaseArchive.zipName(version: "1.2.3", revision: revision) }
    }
    #expect(ReleaseArchive.validVersion("10.0.1"))
    for version in ["1.2", "v1.2.3", "1.2.3-beta", "1.2.3\n"] { #expect(!ReleaseArchive.validVersion(version)) }
}

@Test func aTagNamesTheVersionItReleases() throws {
    #expect(try Workflow.version(fromTag: "v1.2.3") == "1.2.3")
    #expect(try Workflow.version(fromTag: "1.2.3") == "1.2.3")
    #expect(try Workflow.version(fromTag: "") == "")
    for tag in ["v", "vv1.2.3", "v1.2", "release-1.2.3"] {
        #expect(throws: Failure.self) { try Workflow.version(fromTag: tag) }
    }
}

@Test func workflowOutputsAreSortedSingleLines() throws {
    #expect(try Workflow.outputLines(["version": "1.2.3", "ready": "true"]) == ["ready=true", "version=1.2.3"])
    let error = #expect(throws: Failure.self) { try Workflow.outputLines(["ready": "true", "name": "a\nevil=1"]) }
    #expect(error?.errorDescription == "Invalid workflow output: name.")
}

@Test func theHelperStaysOutOfTheDockFromLaunch() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    let build = Build(checkout: false, source: folder, prebuilt: folder, patches: folder, tool: folder,
                      engines: EngineCatalog(engines: [.cx26v030]), version: "1.2.3", buildNumber: "1.2.3", installedApp: folder, environment: [:])
    let plist = try AppBuilder.helperPlist(for: build)
    let info = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
    #expect(info["LSUIElement"] as? Bool == true)
    #expect(info["CFBundleExecutable"] as? String == BundleInfo.helperExecutable)
    #expect(info["CFBundleIdentifier"] as? String != BundleInfo.installerID)
}
