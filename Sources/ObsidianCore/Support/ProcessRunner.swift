import Foundation

package enum ProcessRunner {
    @discardableResult
    package static func run(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                            log: URL? = nil, logHeader: String? = nil, requireSuccess: Bool = true, directory: URL? = nil,
                            input: URL? = nil, inheritOutput: Bool = false) throws -> Int32 {
        let process = make(path, arguments, environment: environment, directory: directory)
        let stdin = try input.map(FileHandle.init(forReadingFrom:))
        defer { try? stdin?.close() }
        process.standardInput = stdin ?? FileHandle.nullDevice

        // do use a file for Wine. Its services can
        // inherit the output descriptors and keep a pipe open after the tool exits.
        let handle = try log.map { try appendHandle($0, header: logHeader) }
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

    /// With `input`, the data reaches the tool only through a pipe, never a file or its arguments.
    /// It is written in full before stdout is read, so keep it small (a key): a chatty child
    /// could fill its output pipe and deadlock.
    package static func capture(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                                directory: URL? = nil, showErrors: Bool = false, input: Data? = nil) throws -> String {
        let process = make(path, arguments, environment: environment, directory: directory)
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        if !showErrors { process.standardError = FileHandle.nullDevice }
        try process.run()
        if let stdin, let input {
            try stdin.fileHandleForWriting.write(contentsOf: input)
            try stdin.fileHandleForWriting.close()
        }
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(path) failed.") }
        return String(decoding: data, as: UTF8.self)
    }

    private static func make(_ path: String, _ arguments: [String], environment: [String: String]?,
                             directory: URL?) -> Process {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        return process
    }

    static func appendHandle(_ file: URL, header: String? = nil) throws -> FileHandle {
        try file.parent.makeDirectory()
        let fd = open(file.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure("Could not open \(file.path).") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if let header {
            // The previous process may have exited mid-line.
            let separator = file.size == 0 ? "" : "\n"
            try handle.write(contentsOf: Data("\(separator)\(header)\n".utf8))
        }
        return handle
    }
}

package enum InstallEvent: Sendable {
    case phase(String), step(String), warning(String), download(Int64, Int64), done(String)
}

struct Reporter: Sendable {
    let send: @Sendable (InstallEvent) -> Void
    let file: URL

    func log(_ message: String) {
        guard let handle = try? ProcessRunner.appendHandle(file) else { return }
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
