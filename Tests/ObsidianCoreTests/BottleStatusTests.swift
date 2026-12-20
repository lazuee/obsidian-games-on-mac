import Foundation
import Testing
@testable import ObsidianCore

private func put(_ text: String, _ file: URL, mode: Int = 0o644) throws {
    try Files.write(text, to: file)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
}

private extension Installer {
    var dll: URL { engine.layout.libraries.appending(path: "x86_64-windows/a.dll") }
}

@Test func aPatchedEngineIsUsableAndNamesMissingAppsByOneRule() throws {
    try withBottle { installer in
        let status = installer.status()
        #expect(status.engine)
        #expect(status.patches == .update)
        #expect(status.unpatched.contains("Missing: bottle.app/Contents/Info.plist"))
        #expect(status.unpatched.contains("Missing: ROS Origin.app/Contents/Info.plist"))
    }
}

@Test func aNewerPrebuiltFileNeedsASync() throws {
    try withBottle { installer in
        try put("MZ newer dll", installer.build.prebuilt(for: installer.engine.descriptor).appending(path: "a/a.dll"))
        let status = installer.status()
        #expect(!status.engine)
        #expect(status.patches == .update)
        #expect(status.unpatched.contains("wine/lib/wine/x86_64-windows/a.dll"))
    }
}

@Test func aPatchedFileWithoutItsBackupIsListedOnce() throws {
    try withBottle { installer in
        try Files.removeFile(installer.dll.appendingPathExtension("stock"))
        let status = installer.status()
        #expect(status.patches == .engine)
        #expect(status.unpatched.filter { $0 == "wine/lib/wine/x86_64-windows/a.dll" }.count == 1)
    }
}
