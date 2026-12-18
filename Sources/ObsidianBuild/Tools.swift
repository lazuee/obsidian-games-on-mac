import Foundation
import ObsidianCore

/// No command strings: the compiler, SDK and Wine paths may contain spaces.
struct Tools {
    var environment = Paths.env

    mutating func selectXcode() {
        let developer = "/Applications/Xcode.app/Contents/Developer"
        if environment["DEVELOPER_DIR", default: ""].isEmpty, URL(filePath: developer).isDirectory {
            environment["DEVELOPER_DIR"] = developer
        }
    }

    func run(_ tool: String, _ arguments: [String], in directory: URL? = nil,
             log: URL? = nil, input: URL? = nil) throws {
        if let log { try Files.removeFile(log) }
        let code = try ProcessRunner.run("/usr/bin/env", [tool] + arguments, environment: environment,
                                         log: log, requireSuccess: false, directory: directory,
                                         input: input, inheritOutput: true)
        guard code == 0 else {
            if let log { _ = try? ProcessRunner.run("/usr/bin/tail", ["-30", log.path], inheritOutput: true) }
            let hint = log.map { " See \($0.path)." } ?? ""
            throw Failure("\(tool) failed (status \(code)).\(hint)")
        }
    }

    func output(_ tool: String, _ arguments: [String], in directory: URL? = nil) throws -> String {
        try ProcessRunner.capture("/usr/bin/env", [tool] + arguments, environment: environment,
                                  directory: directory, showErrors: true).trimmingCharacters(in: .newlines)
    }
}
