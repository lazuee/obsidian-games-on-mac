import Foundation

extension Installer {
    func installGame(from file: URL) throws {
        report.send(.phase(BundleInfo.appName))
        try wine.requireStopped()
        try engine.verifyPrebuilt()
        try verifyEngine()
        try Setup.withInstaller(file, in: locations, report: report) { setup in
            report.step("Running the Obsidian Games setup")
            try locations.build.makeDirectory()
            let log = locations.build.appending(path: "game-setup.log")
            try Files.removeFile(log)
            if try !wine.run(.setup(executable: setup, log: log)) {
                report.warn("The setup reported an error; checking what it installed.")
            }
            if let data = try? Data(contentsOf: log) { report.log(String(decoding: data, as: UTF8.self)) }
            wine.server("-w")
        }

        // The setup can return success even after rolling back its files.
        let registry = Registry(locations)
        guard let root = registry.gameFolder, root.isDirectory else {
            throw Failure("The setup did not finish: the game client is not on disk.")
        }
        guard registry.launcher != nil else { throw Failure("The setup did not finish: there is no obs_launcher.exe.") }
        report.step("Writing installs.json for the launcher")
        try GameIndex(locations: locations, report: report).write(root: root, version: registry.version)
        try configure()
        try verifyEngine()
        try Files.write(build.version + "\n", to: locations.ready)
    }
}
