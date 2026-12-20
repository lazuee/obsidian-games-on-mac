import Foundation
import Testing
@testable import ObsidianCore

private let mebibyte: Int64 = 1_048_576

@Test func theHostNeedsRosettaAndRoomForTheEngine() throws {
    try withBottle { installer in
        let wine = FakeWine(installer.locations)
        wine.hasRosetta = false
        var error = #expect(throws: Failure.self) { try wine.checkHost(mebibytes: 256) }
        #expect(error?.errorDescription
            == "Rosetta is not installed. Run in Terminal: softwareupdate --install-rosetta --agree-to-license")

        wine.hasRosetta = true
        wine.freeBytes = 256 * mebibyte - 1
        error = #expect(throws: Failure.self) { try wine.checkHost(mebibytes: 256) }
        #expect(error?.errorDescription == "Not enough free disk space (needs about 256 MB).")

        for free in [256 * mebibyte, nil] {
            wine.freeBytes = free
            try wine.checkHost(mebibytes: 256)
        }
        #expect(installer.locations.support.isDirectory && installer.locations.cache.isDirectory)
    }
}

@Test func aSyncWithoutRoomChangesNothing() throws {
    try withBottle { base in
        let wine = FakeWine(base.locations)
        wine.freeBytes = 100 * mebibyte
        let installer = try base.with(wine)
        let error = #expect(throws: Failure.self) { try installer.perform(.patches) }
        #expect(error?.errorDescription == "Not enough free disk space (needs about 256 MB).")
        #expect(wine.plans.isEmpty)
    }
}

@Test func anInterruptedRenameFromAShellReleaseIsUndone() throws {
    try withBottle { installer in
        let locations = installer.locations
        let backup = Files.previous(locations.prefix)
        try FileManager.default.moveItem(at: locations.prefix, to: backup)
        try FakeWine(locations).recoverBottle()
        #expect(Prefix.isIntel(locations.prefix))
        #expect(!backup.exists)
    }
}

@Test func onlyA64BitPrefixOrAnEmptyFolderCanBeUsed() throws {
    try withBottle { installer in
        let locations = installer.locations, wine = FakeWine(installer.locations)
        try wine.recoverBottle()

        // Switching engines converts the prefix, so an ARM64 one is kept.
        let kernel = locations.prefix.appending(path: "drive_c/windows/system32/kernel32.dll")
        try peImage(machine: 0xaa64, characteristics: 0x2022, magic: 0x20b).write(to: kernel)
        try wine.recoverBottle()

        try peImage(machine: 0x014c, characteristics: 0x2102, magic: 0x10b).write(to: kernel)
        var error = #expect(throws: Failure.self) { try wine.recoverBottle() }
        #expect(error?.errorDescription
            == "The existing prefix isn't a 64-bit Wine prefix. Keep the existing bottle and use a separate one.")

        try FileManager.default.removeItem(at: locations.prefix.appending(path: "drive_c"))
        try Files.write("", to: locations.prefix.appending(path: "user.reg"))
        error = #expect(throws: Failure.self) { try wine.recoverBottle() }
        #expect(error?.errorDescription == "The existing prefix has no drive_c. Back up and move \(locations.prefix.path) first.")

        try FileManager.default.removeItem(at: locations.prefix)
        try wine.recoverBottle()
        try locations.prefix.makeDirectory()
        try wine.recoverBottle()
    }
}
