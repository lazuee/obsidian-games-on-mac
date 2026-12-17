import Foundation
import Testing
@testable import ObsidianCore

/// An xz archive starts with these bytes; anything else is a sign-in page or a proxy.
private let archive = Data([0xfd, 0x37, 0x7a, 0x58, 0x5a, 0]) + Data("the engine".utf8)
private let mainURL = URL(string: "https://github.com/test/engine/releases/download/1/engine.tar.xz")!
private let mirrorURL = URL(string: "https://api.github.com/repos/test/engine/releases/assets/1")!

private func descriptor(for archive: Data) throws -> EngineDescriptor {
    let file = FileManager.default.temporaryDirectory.appending(path: "og-archive-\(UUID())")
    try archive.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    return EngineDescriptor(name: "test", title: "Test", sha256: try Files.sha256(file), loaderHash: "", layout: "1",
                            renderer: "test", rendererHash: "", legacyConfig: "", url: mainURL, alternate: mirrorURL,
                            bytes: Int64(archive.count), files: [], legacy: [:])
}

/// Requests the download made, and what each one does to the partial file.
private final class FakeTransport: @unchecked Sendable {
    enum Reply {
        /// A 200: the file starts over with these bytes.
        case whole(Data)
        /// A 206: these bytes follow what the file holds.
        case rest(Data)
        /// The connection drops after writing these bytes.
        case drop(Data, Error)
    }
    var replies: [Reply]
    private(set) var requests: [(url: URL, range: String?)] = []
    private(set) var pauses: [TimeInterval] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func send(_ request: URLRequest, _ partial: URL) throws {
        requests.append((request.url!, request.value(forHTTPHeaderField: "Range")))
        guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
        switch replies.removeFirst() {
        case .whole(let data): try data.write(to: partial)
        case .rest(let data): try append(data, to: partial)
        case .drop(let data, let error):
            try append(data, to: partial)
            throw error
        }
    }

    private func append(_ data: Data, to file: URL) throws {
        if !file.exists { try Data().write(to: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }
}

private func withDownloader(_ replies: [FakeTransport.Reply], archive bytes: Data = archive,
                            _ body: (Downloader, FakeTransport, URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
    try folder.makeDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let transport = FakeTransport(replies)
    let downloader = Downloader(engine: try descriptor(for: bytes), folder: folder,
                                report: Reporter(send: { _ in }, file: folder.appending(path: "install.log")),
                                transport: transport.send, pause: { _ in })
    try body(downloader, transport, folder)
}

private let dropped = URLError(.networkConnectionLost)

@Test func aVerifiedDownloadIsUsedWithoutTheNetwork() throws {
    try withDownloader([]) { downloader, transport, folder in
        try archive.write(to: folder.appending(path: "engine.tar.xz"))
        let file = try downloader.fetch()
        #expect(file == folder.appending(path: "engine.tar.xz"))
        #expect(transport.requests.isEmpty)
    }
}

@Test func anInterruptedDownloadResumesWhereItStopped() throws {
    try withDownloader([.drop(archive.prefix(8), dropped), .rest(archive.dropFirst(8))]) { downloader, transport, folder in
        let data = try Data(contentsOf: downloader.fetch())
        #expect(data == archive)
        #expect(transport.requests.map(\.range) == [nil, "bytes=8-"])
        #expect(transport.requests.allSatisfy { $0.url == mainURL })
        #expect(!folder.appending(path: "engine.tar.xz.part").exists)
    }
}

@Test func theMirrorTakesOverAfterTheMainURLFailsFourTimes() throws {
    try withDownloader([.drop(Data(), dropped), .drop(Data(), dropped), .drop(Data(), dropped), .drop(Data(), dropped),
                        .whole(archive)]) { downloader, transport, _ in
        _ = try downloader.fetch()
        #expect(transport.requests.map(\.url) == Array(repeating: mainURL, count: 4) + [mirrorURL])
    }
}

@Test func aWrongChecksumIsDiscardedAndTheMirrorTried() throws {
    let wrong = archive.prefix(archive.count - 1) + Data("X".utf8)
    try withDownloader([.whole(wrong), .whole(archive)]) { downloader, transport, _ in
        let data = try Data(contentsOf: downloader.fetch())
        #expect(data == archive)
        #expect(transport.requests.map(\.url) == [mainURL, mirrorURL])
        #expect(transport.requests.map(\.range) == [nil, nil])
    }
}

@Test func aSignInPageIsDiscardedAndExplained() throws {
    let page = Data("<html>Sign in".utf8)
    try withDownloader([.drop(page, dropped), .drop(page, dropped)]) { downloader, transport, folder in
        let error = #expect(throws: Failure.self) { try downloader.fetch() }
        #expect(error?.errorDescription == "Wine download failed. The server returned a different file. "
            + "Check for a Wi-Fi sign-in page or proxy. Retry to resume, or download \(mainURL) into \(folder.path).")
        #expect(transport.requests.map(\.url) == [mainURL, mirrorURL])
        #expect(!folder.appending(path: "engine.tar.xz.part").exists)
    }
}

@Test func aFullDiskStopsTheDownloadAtOnce() throws {
    let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
    try withDownloader([.drop(archive.prefix(4), full)]) { downloader, transport, _ in
        let error = #expect(throws: Failure.self) { try downloader.fetch() }
        #expect(error?.errorDescription == "Not enough disk space for the Wine engine download.")
        #expect(transport.requests.count == 1)
    }
}

@Test func everyAttemptFailingSaysWhyAndKeepsThePartialToResume() throws {
    try withDownloader([.drop(archive.prefix(8), dropped)]) { downloader, transport, folder in
        var paused: [TimeInterval] = []
        let waiting = Downloader(engine: downloader.engine, folder: folder, report: downloader.report,
                                 transport: transport.send, pause: { paused.append($0) })
        let error = #expect(throws: Failure.self) { try waiting.fetch() }
        let offline = URLError(.notConnectedToInternet).localizedDescription
        #expect(error?.errorDescription == "Wine download failed. \(offline) Retry to resume, "
            + "or download \(mainURL) into \(folder.path).")
        #expect(transport.requests.count == 6)
        #expect(transport.requests.dropFirst().allSatisfy { $0.range == "bytes=8-" })
        #expect(paused == [2, 2, 2, 2])
        #expect(folder.appending(path: "engine.tar.xz.part").size == 8)
    }
}

@Test func aLeftoverPartialThatCannotBeTheArchiveStartsOver() throws {
    for leftover in [Data("<html>".utf8), archive + Data("more".utf8)] {
        try withDownloader([.whole(archive)]) { downloader, transport, folder in
            try leftover.write(to: folder.appending(path: "engine.tar.xz.part"))
            _ = try downloader.fetch()
            #expect(transport.requests.map(\.range) == [nil])
        }
    }
}

/// Answers every request with one scripted response, instead of the network.
private final class StubServer: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var reply: (URLRequest) -> (url: URL, status: Int, headers: [String: String], body: Data) = {
        ($0.url!, 500, [:], Data())
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let reply = Self.reply(request)
        let response = HTTPURLResponse(url: reply.url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// The stub's reply is shared, so these run one at a time.
@Suite(.serialized) struct TransferTests {
    private func receive(into partial: URL, holding start: Data? = nil,
                         _ reply: @escaping (URLRequest) -> (url: URL, status: Int, headers: [String: String], body: Data))
        throws {
        if let start { try start.write(to: partial) }
        StubServer.reply = reply
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let report = Reporter(send: { _ in }, file: partial.parent.appending(path: "install.log"))
        var request = URLRequest(url: mainURL)
        if let start { request.setValue("bytes=\(start.count)-", forHTTPHeaderField: "Range") }
        try Transfer(partial, total: Int64(archive.count), engine: descriptor(for: archive), report: report,
                     configuration: configuration).receive(request)
    }

    private func withPartial(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "og-tests-\(UUID())")
        try folder.makeDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder.appending(path: "engine.tar.xz.part"))
    }

    private func failure(_ body: () throws -> Void) -> String? {
        do { try body() } catch { return error.localizedDescription }
        return nil
    }

    @Test func aRangeResponseContinuesThePartial() throws {
        try withPartial { partial in
            try receive(into: partial, holding: archive.prefix(8)) {
                ($0.url!, 206, ["Content-Range": "bytes 8-\(archive.count - 1)/\(archive.count)"], archive.dropFirst(8))
            }
            #expect(try Data(contentsOf: partial) == archive)
        }
    }

    @Test func aFullResponseStartsThePartialOver() throws {
        try withPartial { partial in
            try receive(into: partial, holding: Data("stale!!!".utf8)) { ($0.url!, 200, [:], archive) }
            #expect(try Data(contentsOf: partial) == archive)
        }
    }

    @Test func eachBadResponseSaysWhatWentWrong() throws {
        let length = archive.count
        try withPartial { partial in
            #expect(failure {
                try receive(into: partial, holding: archive.prefix(8)) {
                    ($0.url!, 206, ["Content-Range": "bytes 0-\(length - 1)/\(length)"], archive)
                }
            } == "Unexpected download range.")
        }
        try withPartial { partial in
            #expect(failure {
                try receive(into: partial, holding: archive.prefix(8)) { ($0.url!, 416, [:], Data()) }
            } == "The server could not resume this download.")
            #expect(!partial.exists)
        }
        try withPartial { partial in
            #expect(failure { try receive(into: partial) { ($0.url!, 404, [:], Data()) } } == "The server returned HTTP 404.")
        }
        try withPartial { partial in
            #expect(failure {
                try receive(into: partial) { _ in (URL(string: "https://downloads.example.com/engine")!, 200, [:], archive) }
            } == "The download came from an unexpected server.")
            #expect(!partial.exists)
        }
        try withPartial { partial in
            #expect(failure { try receive(into: partial) { ($0.url!, 200, [:], archive + Data("x".utf8)) } }
                == "The download is larger than expected.")
        }
        try withPartial { partial in
            #expect(failure { try receive(into: partial) { ($0.url!, 200, [:], archive.prefix(8)) } }
                == "The transfer stopped at 8 of \(length) bytes.")
        }
    }

    @Test func aDownloadMayEndOnGitHubsAssetServers() throws {
        try withPartial { partial in
            try receive(into: partial) { _ in
                (URL(string: "https://release-assets.githubusercontent.com/engine")!, 200, [:], archive)
            }
            #expect(try Data(contentsOf: partial) == archive)
        }
    }
}
