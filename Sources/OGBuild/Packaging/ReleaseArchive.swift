import Foundation
import ObsidianCore

enum ReleaseArchive {
    static func validVersion(_ version: String) -> Bool {
        version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil
    }

    // The appcast and the old patch 028 updater (v1.0.0, v1.0.1) request
    // this exact ZIP name from the version tag. Only snapshots get a revision suffix.
    static func create(in output: URL, expectedVersion: String? = nil, revision: String? = nil) throws -> URL {
        let app = AppBuilder.app
        return try Files.locked(URL(filePath: app.path + ".lock"), "Another app build is running.") {
            let plist = app.appending(path: "Contents/Info.plist")
            guard !app.isLink, let info = NSDictionary(contentsOf: plist),
                  info["CFBundleIdentifier"] as? String == AppBuilder.identifier,
                  let version = info["CFBundleShortVersionString"] as? String,
                  validVersion(version),
                  expectedVersion == nil || expectedVersion == version else {
                throw Failure("Missing or incompatible app at \(app.path). Run swift run ogbuild app first.")
            }
            var name = "Obsidian-Games-\(version)"
            if let revision {
                guard revision.wholeMatch(of: /[a-fA-F0-9]{7,64}/) != nil else { throw Failure("Invalid snapshot revision.") }
                name += "-\(revision.prefix(7))"
            }
            name += ".zip"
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
