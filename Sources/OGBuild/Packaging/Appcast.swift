import Foundation
import ObsidianCore

/// The Sparkle feed of one release. Each release carries its own appcast.xml
/// and the app reads the latest one (BundleInfo.feedURL), so it lists only
/// this release.
enum Appcast {
    static let name = "appcast.xml"
    private static let signer = Paths.source.appending(path: ".build/artifacts/sparkle/Sparkle/bin/sign_update")

    static func create(zip: URL, version: String, notes: String, key: String, in output: URL) throws -> URL {
        guard ReleaseArchive.validVersion(version), zip.lastPathComponent == "Obsidian-Games-\(version).zip" else {
            throw Failure("Expected the release ZIP of version \(version).")
        }
        guard signer.executable else { throw Failure("Missing \(signer.path). Run swift package resolve.") }
        let signature = try sign(zip, key: key)
        let length = try Files.fm.attributesOfItem(atPath: zip.path)[.size] as? Int ?? 0
        let release = "https://github.com/\(BundleInfo.repository)/releases"
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        // CFBundleVersion is the release version too (Paths.buildNumber).
        let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <title>\(BundleInfo.appName)</title>
                <item>
                  <title>\(BundleInfo.appName) \(version)</title>
                  <pubDate>\(date.string(from: Date()))</pubDate>
                  <sparkle:version>\(version)</sparkle:version>
                  <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
                  <sparkle:minimumSystemVersion>\(BundleInfo.minimumSystem)</sparkle:minimumSystemVersion>
                  <sparkle:fullReleaseNotesLink>\(release)/tag/v\(version)</sparkle:fullReleaseNotesLink>
                  <description sparkle:format="markdown"><![CDATA[\(notes.replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>"))]]></description>
                  <enclosure url="\(release)/download/v\(version)/\(zip.lastPathComponent)" length="\(length)"
                             type="application/octet-stream" sparkle:edSignature="\(signature)"/>
                </item>
              </channel>
            </rss>

            """
        _ = try XMLDocument(data: Data(xml.utf8))
        let file = output.appending(path: name)
        try Files.write(xml, to: file)
        return file
    }

    /// The key goes through a pipe, never a file or the command line.
    private static func sign(_ zip: URL, key: String) throws -> String {
        let process = Process(), input = Pipe(), result = Pipe()
        process.executableURL = signer
        process.arguments = ["--ed-key-file", "-", "-p", zip.path]
        process.standardInput = input
        process.standardOutput = result
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(key.utf8))
        try input.fileHandleForWriting.close()
        let data = try result.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        let signature = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, signature.wholeMatch(of: /[A-Za-z0-9+\/]{86}==/) != nil else {
            throw Failure("sign_update could not sign \(zip.lastPathComponent).")
        }
        return signature
    }
}
