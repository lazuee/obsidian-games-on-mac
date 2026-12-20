import Foundation
import ObsidianCore

extension ComponentBuilder {
    // Turning off the cursor plane drops fullscreen Metal out of direct presentation.
    func checkCursor() throws {
        let driver = work.appending(path: "src-patched/\(dll)")
        let files = try Files.fm.contentsOfDirectory(at: driver, includingPropertiesForKeys: nil)
            .filter { ["m", "c"].contains($0.pathExtension) }
        guard !files.isEmpty else { throw Failure("Missing Mac driver sources.") }
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
            if code.contains(/(?m)^[ \t]*[^\/\*\s].*(\[NSCursor (hide|unhide)\]|CGDisplay(Hide|Show)Cursor)/) {
                throw Failure("The Mac driver disables the cursor plane in \(file.path).")
            }
        }
    }

    func checkABI() throws {
        for file in outputs {
            let original = engine.libraries.appending(path: file.target)
            let stock = product(file, variant: "stock")
            let patched = product(file, variant: "patched")
            if file.mode == 0o644 {
                try checkPE(original, stock, patched)
            } else if component == .win32u || target.arch == .arm64 {
                try checkUnix(original, stock, patched)
            } else { continue }
            guard !Files.fm.contentsEqual(atPath: stock.path, andPath: patched.path) else {
                throw Failure("The patches did not change \(file.target).")
            }
        }
    }

    /// The stock build must link and export what the engine's file does, which
    /// shows it was configured as the engine. The patches keep the libraries;
    /// only win32u's must also keep its imports.
    private func checkUnix(_ original: URL, _ stock: URL, _ patched: URL) throws {
        func links(_ file: URL) throws -> [Substring] {
            Array(try tools.output("otool", ["-L", file.path]).split(separator: "\n").dropFirst())
        }
        func exports(_ file: URL) throws -> [Substring] {
            try tools.output("nm", ["-gU", file.path]).split(separator: "\n")
                .compactMap { $0.split(whereSeparator: \.isWhitespace).last }.sorted()
        }
        let linked = try links(stock)
        guard try links(original).map({ $0.split(whereSeparator: \.isWhitespace).first }) ==
                linked.map({ $0.split(whereSeparator: \.isWhitespace).first }),
              try exports(original) == exports(stock) else { throw Failure("Stock \(stock.lastPathComponent) does not match the engine.") }
        guard try linked == links(patched) else { throw Failure("The patches change \(stock.lastPathComponent)'s libraries.") }
        guard component == .win32u else { return }
        guard try tools.output("nm", ["-u", stock.path]) == tools.output("nm", ["-u", patched.path]) else {
            throw Failure("The patches change win32u's imports.")
        }
        let names = try tools.output("nm", [patched.path]).split(separator: "\n")
        guard names.filter({ $0.hasSuffix(" T _NtUserGetWindowBand") }).count == 1 else {
            throw Failure("Missing NtUserGetWindowBand implementation.")
        }
    }

    /// The imports the patches add to a PE file, sorted; nil when they add none.
    private func addedImports(for file: URL) -> [String]? {
        switch file.lastPathComponent {
        // Patches 007 and 019, plus the pipe server in cx26/037.
        case "winemac.drv":
            var names = ["CloseHandle", "CreateThread", "GetWindow", "IsWindowEnabled", "IsWindowVisible",
                         "PostMessageW", "SetThreadDescription"]
            if target.supportsDiscordRPC {
                names += ["ConnectNamedPipe", "CreateEventW", "CreateNamedPipeW", "DisconnectNamedPipe",
                          "GetOverlappedResult", "ReadFile", "WaitForSingleObject", "WriteFile"]
            }
            return names.sorted()
        // Patch 015's syscall thunk for 32-bit code.
        case "wow64win.dll": return ["NtUserGetWindowBand"]
        default: return nil
        }
    }

    private func checkPE(_ original: URL, _ stock: URL, _ patched: URL) throws {
        let read = mingw.appending(path: "llvm-readobj").path
        func symbols(_ file: URL, exports: Bool = false) throws -> [String] {
            let command = exports ? "--coff-exports" : "--coff-imports"
            return try tools.output(read, [command, file.path]).split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("Name:") || (!exports && $0.hasPrefix("Symbol:")) }.sorted()
        }
        func sections(_ file: URL) throws -> [String] {
            try tools.output(mingw.appending(path: "llvm-objdump").path, ["-h", file.path])
                .split(separator: "\n").compactMap { line in
                    let fields = line.split(whereSeparator: \.isWhitespace)
                    guard fields.count > 1, Int(fields[0]) != nil, !fields[1].hasPrefix(".debug_"),
                          !fields[1].hasPrefix(".buildid") else { return nil }
                    return String(fields[1])
                }
        }
        // Only engine-vs-stock may differ in these llvm-mingw runtime symbols.
        var exceptions = component == .winemac ? [] : ["__C_specific_handler", "RtlUnwind"]
        if component == .user32 { exceptions.append("_aulldiv") }
        if component == .d3dcompiler { exceptions += ["__chkstk", "_chkstk", "wcslen"] }
        if component == .ws2_32 && original.path.contains("/x86_64-windows/") { exceptions.append("wcslen") }
        func filtered(_ imports: [String]) -> [String] {
            imports.filter { line in !exceptions.contains(where: { line.hasPrefix("Symbol: \($0) (") }) }
        }
        let before = try symbols(stock), after = try symbols(patched)
        guard !before.isEmpty, try filtered(symbols(original)) == filtered(before),
              try sections(original) == sections(stock) else {
            throw Failure("Stock imports or sections differ from the engine for \(stock.path).")
        }
        if let expected = addedImports(for: patched) {
            // Compare multisets, not sets.
            var extra = after
            for symbol in before {
                guard let index = extra.firstIndex(of: symbol) else { throw Failure("Lost import: \(symbol).") }
                extra.remove(at: index)
            }
            // An ARM64X file imports each symbol once for its native and once for its EC code.
            let names = extra.compactMap { $0.split(separator: " ").dropFirst().first.map(String.init) }
            let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
            guard counts.keys.sorted() == expected, Set(counts.values).count == 1 else {
                throw Failure("Unexpected \(patched.lastPathComponent) imports: \(extra).")
            }
        } else {
            let exports = try symbols(stock, exports: true)
            guard !exports.isEmpty, try symbols(original, exports: true) == exports,
                  try symbols(patched, exports: true) == exports, before == after else {
                throw Failure("Unexpected exports or imports for \(patched.path).")
            }
        }
    }
}
