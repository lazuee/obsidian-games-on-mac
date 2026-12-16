import Foundation

package enum ProcessRunner {
    @discardableResult
    package static func run(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                            log: URL? = nil, requireSuccess: Bool = true, directory: URL? = nil,
                            input: URL? = nil, inheritOutput: Bool = false) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        let stdin = try input.map(FileHandle.init(forReadingFrom:))
        defer { try? stdin?.close() }
        process.standardInput = stdin ?? FileHandle.nullDevice

        // do use a file for Wine. Its services can
        // inherit the output descriptors and keep a pipe open after the tool exits.
        let handle = try log.map(appendHandle)
        defer { try? handle?.close() }
        if let handle {
            process.standardOutput = handle
            process.standardError = handle
        } else if !inheritOutput {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        try process.run()
        process.waitUntilExit()
        if requireSuccess && process.terminationStatus != 0 {
            let hint = log.map { " See \($0.path)." } ?? ""
            throw Failure("\(URL(filePath: path).lastPathComponent) failed (status \(process.terminationStatus)).\(hint)")
        }
        return process.terminationStatus
    }

    package static func capture(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                                directory: URL? = nil, showErrors: Bool = false) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        if !showErrors { process.standardError = FileHandle.nullDevice }
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(path) failed.") }
        return String(decoding: data, as: UTF8.self)
    }

    static func appendHandle(_ file: URL) throws -> FileHandle {
        try file.parent.makeDirectory()
        let fd = open(file.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure("Could not open \(file.path).") }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}

package enum InstallEvent: Sendable {
    case phase(String), step(String), warning(String), download(Int64, Int64), done(String)
}

struct Reporter: Sendable {
    let send: @Sendable (InstallEvent) -> Void

    func log(_ message: String) {
        guard let handle = try? ProcessRunner.appendHandle(Paths.log) else { return }
        defer { try? handle.close() }
        try? handle.write(contentsOf: Data("\(Date().ISO8601Format()) \(message)\n".utf8))
    }

    func step(_ message: String) {
        log(message)
        send(.step(message))
    }

    func warn(_ message: String) {
        log("WARNING: \(message)")
        send(.warning(message))
    }
}
