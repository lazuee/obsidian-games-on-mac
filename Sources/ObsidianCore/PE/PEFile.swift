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
    /// IMAGE_FILE_DLL in the COFF characteristics.
    package let isDLL: Bool

    package init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let image = Image(handle: handle, size: Int(try handle.seekToEnd()))

        guard let dos = image.read(0, 64), dos.u16(0) == 0x5A4D, let peOffset = dos.u32(0x3C).map(Int.init),
              let header = image.read(peOffset, 24), header.u32(0) == 0x0000_4550 else { throw ParseError.notPE }
        guard let rawMachine = header.u16(4), let optionalSize = header.u16(20).map(Int.init),
              let characteristics = header.u16(22) else { throw ParseError.truncated }

        guard let optional = image.read(peOffset + 24, optionalSize), let magic = optional.u16(0) else {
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

        machine = Machine(rawMachine)
        is64Bit = is64
        isDotNet = directory(14) != nil
        isDLL = characteristics & 0x2000 != 0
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
}
