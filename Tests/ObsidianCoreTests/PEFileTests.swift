import Foundation
import Testing
@testable import ObsidianCore

// Synthetic headers in temporary directories, never a real prefix.

/// A minimal PE image: DOS header, PE signature, COFF header and the
/// first bytes of the optional header.
private func peImage(machine: UInt16, characteristics: UInt16, magic: UInt16) -> Data {
    func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xff), UInt8(value >> 8)] }
    var bytes = [UInt8](repeating: 0, count: 64)
    bytes[0] = 0x4d
    bytes[1] = 0x5a
    bytes[0x3c] = 64
    let optionalSize: UInt16 = 112
    bytes += [0x50, 0x45, 0, 0] + le16(machine) + le16(1) + [UInt8](repeating: 0, count: 12)
    bytes += le16(optionalSize) + le16(characteristics)
    bytes += le16(magic) + [UInt8](repeating: 0, count: Int(optionalSize) - 2)
    return Data(bytes)
}

private func withPrefix(kernel: Data, _ body: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "drive_c/windows/system32/kernel32.dll")
    try file.parent.makeDirectory()
    try kernel.write(to: file)
    try body(root)
}

@Test func intelPrefixNeedsAnX64DLL() throws {
    let cases: [(Data, Bool)] = [
        (peImage(machine: 0x8664, characteristics: 0x2022, magic: 0x20b), true),
        (peImage(machine: 0x014c, characteristics: 0x2102, magic: 0x10b), false),
        (peImage(machine: 0x8664, characteristics: 0x0022, magic: 0x20b), false),
        (peImage(machine: 0xaa64, characteristics: 0x2022, magic: 0x20b), false),
        (Data("not a PE file".utf8), false),
    ]
    for (kernel, intel) in cases {
        try withPrefix(kernel: kernel) { prefix in
            #expect(Wine.intelPrefix(prefix) == intel)
        }
    }
}

@Test func peFileReadsTheDLLFlag() throws {
    try withPrefix(kernel: peImage(machine: 0x8664, characteristics: 0x2022, magic: 0x20b)) { prefix in
        let pe = try PEFile(url: prefix.appending(path: "drive_c/windows/system32/kernel32.dll"))
        #expect(pe.machine == .x64 && pe.is64Bit && pe.isDLL && !pe.isDotNet)
    }
    try withPrefix(kernel: peImage(machine: 0x014c, characteristics: 0x0102, magic: 0x10b)) { prefix in
        let pe = try PEFile(url: prefix.appending(path: "drive_c/windows/system32/kernel32.dll"))
        #expect(pe.machine == .x86 && !pe.is64Bit && !pe.isDLL)
    }
}
