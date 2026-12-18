import Foundation
import ObsidianCore

enum ReleaseArchive {
    static func validVersion(_ version: String) -> Bool {
        version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil
    }

    /// A release's ZIP, or a snapshot's with the commit it was built from.
    /// The appcast and the old patch 028 updater (v1.0.0, v1.0.1) request
    /// this exact name from the version tag.
    static func zipName(version: String, revision: String? = nil) throws -> String {
        var name = BundleInfo.releaseZip(version: version)
        if let revision {
            guard revision.wholeMatch(of: /[a-fA-F0-9]{7,64}/) != nil else { throw Failure("Invalid snapshot revision.") }
            name += "-\(revision.prefix(7))"
        }
        return name + ".zip"
    }

    static func create(from app: URL, in output: URL, expectedVersion: String? = nil, revision: String? = nil) throws -> URL {
        return try Files.locked(URL(filePath: app.path + ".lock"), "Another app build is running.") {
            guard !app.isLink, let info = AppBuilder.info(of: app),
                  let version = info["CFBundleShortVersionString"] as? String,
                  validVersion(version),
                  expectedVersion == nil || expectedVersion == version else {
                throw Failure("Missing or incompatible app at \(app.path). Run swift run ogbuild app first.")
            }
            let name = try zipName(version: version, revision: revision)
            try Files.requireOutside(output.parent, of: app)
            let tools = Tools()
            try tools.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
            try Files.publishNewDirectory(output) { stage in
                let zip = stage.appending(path: name)
                // ditto preserves the resource forks, modes and bundle signature.
                try tools.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
                try Files.write("\(try Files.sha256(zip))  \(name)\n", to: stage.appending(path: "SHA256SUMS"))
            }
            return output.appending(path: name)
        }
    }
}
