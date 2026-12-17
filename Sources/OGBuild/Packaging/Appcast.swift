import Foundation
import ObsidianCore

/// The Sparkle feed of one release. Each release carries its own appcast.xml
/// and the app reads the latest one (BundleInfo.feedURL), so it lists only
/// this release.
enum Appcast {
    static let name = "appcast.xml"

    static func create(zip: URL, version: String, notes: String, key: String, in output: URL, from build: Build) throws -> URL {
        let signer = build.source.appending(path: ".build/artifacts/sparkle/Sparkle/bin/sign_update")
        guard ReleaseArchive.validVersion(version),
              zip.lastPathComponent == BundleInfo.releaseZip(version: version) + ".zip" else {
            throw Failure("Expected the release ZIP of version \(version).")
        }
        guard signer.executable else { throw Failure("Missing \(signer.path). Run swift package resolve.") }
        let signature = try sign(zip, key: key, with: signer)
        let length = try Files.fm.attributesOfItem(atPath: zip.path)[.size] as? Int ?? 0
        let xml = feed(version: version, zip: zip.lastPathComponent, length: length, signature: signature,
                       notes: notes, date: Date())
        _ = try XMLDocument(data: Data(xml.utf8))
        let file = output.appending(path: name)
        try Files.write(xml, to: file)
        return file
    }

    /// The feed of one release, whose ZIP is `zip` in the version's tag.
    static func feed(version: String, zip: String, length: Int, signature: String, notes: String, date: Date) -> String {
        let release = BundleInfo.releasesURL
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        // CFBundleVersion is the release version too (Build.buildNumber).
        return """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <title>\(BundleInfo.appName)</title>
                <item>
                  <title>\(BundleInfo.appName) \(version)</title>
                  <pubDate>\(format.string(from: date))</pubDate>
                  <sparkle:version>\(version)</sparkle:version>
                  <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
                  <sparkle:minimumSystemVersion>\(BundleInfo.minimumSystem)</sparkle:minimumSystemVersion>
                  <sparkle:fullReleaseNotesLink>\(release)/tag/v\(version)</sparkle:fullReleaseNotesLink>
                  <description sparkle:format="markdown"><![CDATA[\(notes.replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>"))]]></description>
                  <enclosure url="\(release)/download/v\(version)/\(zip)" length="\(length)"
                             type="application/octet-stream" sparkle:edSignature="\(signature)"/>
                </item>
              </channel>
            </rss>

            """
    }

    /// The key goes through a pipe, never a file or the command line.
    private static func sign(_ zip: URL, key: String, with signer: URL) throws -> String {
        let failure = Failure("sign_update could not sign \(zip.lastPathComponent).")
        let output: String
        do {
            output = try ProcessRunner.capture(signer.path, ["--ed-key-file", "-", "-p", zip.path],
                                               showErrors: true, input: Data(key.utf8))
        } catch is Failure { throw failure }
        let signature = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard signature.wholeMatch(of: /[A-Za-z0-9+\/]{86}==/) != nil else { throw failure }
        return signature
    }
}
