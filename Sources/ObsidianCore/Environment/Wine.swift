import Foundation

struct Wine: Sendable {
    let locations: Locations
    let build: Build

    @discardableResult
    func run(_ args: [String], prefix: URL? = nil, extra: [String: String] = [:]) throws -> Bool {
        let env = environment(prefix).merging(extra) { _, new in new }
        return try ProcessRunner.run(locations.engine.wine.path, args, environment: env, log: locations.log,
                                     requireSuccess: false) == 0
    }

    func server(_ action: String, prefix: URL? = nil) {
        let server = locations.engine.server
        guard server.executable else { return }
        _ = try? ProcessRunner.run(server.path, [action],
                                   environment: environment(prefix))
    }

    private func environment(_ prefix: URL?) -> [String: String] {
        CrossOverAdapter.environment(prefix: prefix ?? locations.prefix, in: locations, inheriting: build.environment)
    }

    // The server holds writes in memory. Wait before reading user.reg again.
    func flush(_ prefix: URL? = nil) {
        server("-k", prefix: prefix)
        server("-w", prefix: prefix)
    }
}
