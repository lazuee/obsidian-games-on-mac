import Foundation

/// Wine's plans decide how it starts a program. Execution only decides
/// whether to wait for a child or hand it the Mac app's process identity.
struct LaunchCommand: Sendable {
    let loader: URL
    let arguments: [String]
    let workingDirectory: URL?
    let environment: [String: String]
    let log: URL
    var launch: WineLog?

    func run() throws -> Bool {
        try ProcessRunner.run(loader.path, arguments, environment: environment, log: log, logHeader: launch?.header(),
                              requireSuccess: false, directory: workingDirectory) == 0
    }

    // The launcher must inherit this process's identity. The bottle lock and
    // saved descriptors are close-on-exec, including on the fast launch path.
    func execute() throws -> Never {
        let output = try ProcessRunner.appendHandle(log, header: launch?.header())
        let stdout = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3)
        let stderr = fcntl(STDERR_FILENO, F_DUPFD_CLOEXEC, 3)
        let cwd = open(".", O_RDONLY | O_CLOEXEC)
        defer {
            if cwd >= 0 { fchdir(cwd); close(cwd) }
            if stdout >= 0 { dup2(stdout, STDOUT_FILENO); close(stdout) }
            if stderr >= 0 { dup2(stderr, STDERR_FILENO); close(stderr) }
        }
        guard workingDirectory.map({ chdir($0.path) == 0 }) ?? true, dup2(output.fileDescriptor, STDOUT_FILENO) >= 0,
              dup2(output.fileDescriptor, STDERR_FILENO) >= 0 else { throw Failure("Could not prepare the launcher.") }
        let argv = ([loader.path] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        execve(loader.path, argv, envp)
        throw Failure("Could not launch Wine: \(String(cString: strerror(errno)))")
    }
}
