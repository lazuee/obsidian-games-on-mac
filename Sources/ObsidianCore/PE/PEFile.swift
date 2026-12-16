import Foundation

/// The facts about a Windows executable that diagnostics need, read from its
/// headers without running it. The format is Microsoft's PE/COFF.
package struct PEFile: Sendable, Equatable {
    package enum Machine: Sendable, Equatable {
        case x86, x64, arm64, arm64ec, other(UInt16)

        init(_ raw: UInt16) {
            switch raw {
            case 0x014C: self = .x86
            case 0x8664: self = .x64
            case 0xAA64: self = .arm64
            case 0xA641: self = .arm64ec
            default: self = .other(raw)
            }
        }
    }

    package enum Subsystem: Sendable, Equatable {
        case gui, console, other(UInt16)
    }

    package enum ParseError: Error, Equatable {
        case notPE
        case truncated
    }

    package let machine: Machine
    package let subsystem: Subsystem
    package let is64Bit: Bool
    /// A .NET assembly (it has a CLR header).
    package let isDotNet: Bool
    /// Every DLL imported, normal and delay-loaded, lowercased, sorted.
    package let imports: [String]

    package init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let image = Image(handle: handle, size: Int(try handle.seekToEnd()))

        guard let dos = image.read(0, 64), dos.u16(0) == 0x5A4D, let peOffset = dos.u32(0x3C).map(Int.init),
              let header = image.read(peOffset, 24), header.u32(0) == 0x0000_4550 else { throw ParseError.notPE }
        guard let rawMachine = header.u16(4), let sectionCount = header.u16(6).map(Int.init),
              let optionalSize = header.u16(20).map(Int.init) else { throw ParseError.truncated }

        let optionalOffset = peOffset + 24
        guard let optional = image.read(optionalOffset, optionalSize), let magic = optional.u16(0) else {
            throw ParseError.truncated
        }
        let is64 = magic == 0x20B
        let subsystemRaw = optional.u16(68) ?? 0
        switch subsystemRaw {
        case 2: subsystem = .gui
        case 3: subsystem = .console
        default: subsystem = .other(subsystemRaw)
        }
        let directoryCountOffset = is64 ? 108 : 92
        let directoryCount = Int(optional.u32(directoryCountOffset) ?? 0)
        func directory(_ index: Int) -> (rva: Int, size: Int)? {
            guard index < directoryCount, let rva = optional.u32(directoryCountOffset + 4 + index * 8),
                  let size = optional.u32(directoryCountOffset + 8 + index * 8), rva != 0, size != 0 else { return nil }
            return (Int(rva), Int(size))
        }

        var sections: [Section] = []
        if let table = image.read(optionalOffset + optionalSize, sectionCount * 40) {
            for i in 0..<sectionCount {
                let o = i * 40
                sections.append(Section(
                    virtualSize: Int(table.u32(o + 8) ?? 0), virtualAddress: Int(table.u32(o + 12) ?? 0),
                    rawSize: Int(table.u32(o + 16) ?? 0), rawOffset: Int(table.u32(o + 20) ?? 0)))
            }
        }

        var names = Set<String>()
        // Import descriptors: 20 bytes each, the DLL name's RVA at +12; an all-zero one ends the table.
        if let dir = directory(1) {
            var o = 0
            while o + 20 <= max(dir.size, 20 * 4096),
                  let entry = Self.read(image, sections, dir.rva + o, 20),
                  (entry.u32(0) ?? 0) != 0 || (entry.u32(12) ?? 0) != 0 {
                if let nameRVA = entry.u32(12), let name = Self.string(image, sections, Int(nameRVA)) {
                    names.insert(name.lowercased())
                }
                o += 20
            }
        }
        // Delay-load descriptors: 32 bytes each, the DLL name's RVA at +4.
        if let dir = directory(13) {
            var o = 0
            while o + 32 <= dir.size, let entry = Self.read(image, sections, dir.rva + o, 32),
                  let nameRVA = entry.u32(4), nameRVA != 0 {
                if let name = Self.string(image, sections, Int(nameRVA)) { names.insert(name.lowercased()) }
                o += 32
            }
        }

        machine = Machine(rawMachine)
        is64Bit = is64
        isDotNet = directory(14) != nil
        imports = names.sorted()
    }

    private struct Section {
        let virtualSize, virtualAddress, rawSize, rawOffset: Int
    }

    /// Reads at a file offset; nil when the range is not all in the file.
    private struct Image {
        let handle: FileHandle
        let size: Int

        func read(_ offset: Int, _ count: Int) -> Data? {
            guard offset >= 0, count >= 0, offset <= size, count <= size - offset else { return nil }
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }
    }

    private static func offset(_ sections: [Section], _ rva: Int) -> Int? {
        for s in sections where rva >= s.virtualAddress && rva < s.virtualAddress + max(s.virtualSize, s.rawSize) {
            let delta = rva - s.virtualAddress
            return delta < s.rawSize ? s.rawOffset + delta : nil
        }
        return nil
    }

    private static func read(_ image: Image, _ sections: [Section], _ rva: Int, _ count: Int) -> Data? {
        offset(sections, rva).flatMap { image.read($0, count) }
    }

    private static func string(_ image: Image, _ sections: [Section], _ rva: Int) -> String? {
        guard let o = offset(sections, rva), o < image.size else { return nil }
        return image.read(o, min(256, image.size - o))?.cString(0)
    }
}

private extension Data {
    /// Little-endian integers at a byte offset from the start, nil past the end.
    func u8(_ o: Int) -> UInt8? { o >= 0 && o < count ? self[startIndex + o] : nil }

    func u16(_ o: Int) -> UInt16? {
        guard let a = u8(o), let b = u8(o + 1) else { return nil }
        return UInt16(a) | UInt16(b) << 8
    }

    func u32(_ o: Int) -> UInt32? {
        guard let a = u16(o), let b = u16(o + 2) else { return nil }
        return UInt32(a) | UInt32(b) << 16
    }

    /// A NUL-terminated ASCII string starting at `o`.
    func cString(_ o: Int) -> String? {
        guard o >= 0, o < count else { return nil }
        var bytes: [UInt8] = []
        var i = o
        while i < count, let b = u8(i), b != 0 {
            bytes.append(b)
            i += 1
        }
        return String(bytes: bytes, encoding: .ascii)
    }
}
