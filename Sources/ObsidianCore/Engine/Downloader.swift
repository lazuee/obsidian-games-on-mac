import Foundation

/// Fetches and verifies the engine archive, resuming a partial download and
/// falling back to the alternate URL. Returns only an archive whose checksum
/// matches; anything else throws with what the user can do.
struct Downloader {
    /// Sends one request and writes its bytes into the partial file: from its
    /// current size for a range response, from the start for a full one.
    /// Throws when the transfer stops short.
    typealias Transport = (_ request: URLRequest, _ partial: URL) throws -> Void

    let engine: EngineDescriptor
    let folder: URL
    let report: Reporter
    private let transport: Transport
    /// Waits between two attempts on the same URL.
    private let pause: (TimeInterval) -> Void

    init(engine: EngineDescriptor, folder: URL, report: Reporter, transport: Transport? = nil,
         pause: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.engine = engine
        self.folder = folder
        self.report = report
        self.transport = transport ?? { request, partial in
            try Transfer(partial, total: engine.bytes, engine: engine, report: report).receive(request)
        }
        self.pause = pause
    }

    func fetch() throws -> URL {
        let archive = folder.appending(path: engine.url.lastPathComponent)
        let partial = archive.appendingPathExtension("part")
        return try Files.locked(folder.appending(path: ".engine.lock"), "Another engine download is running.") {
            if archive.regularFile, try Files.sha256(archive) == engine.sha256 {
                report.step("Using the verified Wine download")
                return archive
            }
            report.step("Downloading the Wine engine")
            var reason = "Check your internet connection and try again."
            for (url, tries) in [(engine.url, 4), (engine.alternate, 2)] {
                for attempt in 1...tries {
                    if partial.isLink || (partial.exists && (!validStart(partial) || partial.size > engine.bytes)) {
                        try Files.removeFile(partial)
                    }
                    if partial.size < engine.bytes {
                        var request = URLRequest(url: url)
                        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
                        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                        if partial.size > 0 { request.setValue("bytes=\(partial.size)-", forHTTPHeaderField: "Range") }
                        report.log("\(url) attempt \(attempt), offset \(partial.size)")
                        do {
                            try transport(request, partial)
                        } catch {
                            reason = error.localizedDescription
                            report.log("Download failed: \(reason) (\(partial.size) bytes)")
                            if (error as NSError).code == NSFileWriteOutOfSpaceError {
                                throw Failure("Not enough disk space for the Wine engine download.")
                            }
                        }
                    }
                    if partial.size == engine.bytes {
                        let digest = try Files.sha256(partial)
                        if digest == engine.sha256 {
                            guard rename(partial.path, archive.path) == 0 else { throw Failure("Could not save \(archive.path).") }
                            report.log("Verified \(archive.path): SHA-256 \(digest)")
                            return archive
                        }
                        reason = "The checksum did not match (SHA-256 \(digest))."
                        report.log(reason)
                        try Files.removeFile(partial)
                        break
                    }
                    if partial.size > 0 && !validStart(partial) {
                        reason = "The server returned a different file. Check for a Wi-Fi sign-in page or proxy."
                        try Files.removeFile(partial)
                        break
                    }
                    if attempt < tries { pause(2) }
                }
            }
            throw Failure("Wine download failed. \(reason) Retry to resume, or download \(engine.url) into \(folder.path).")
        }
    }

    private func validStart(_ file: URL) -> Bool {
        guard let input = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? input.close() }
        return (try? input.read(upToCount: 6)) == Data([0xfd, 0x37, 0x7a, 0x58, 0x5a, 0])
    }
}

// A serial delegate writes into the existing .part cache, even across a change
// of GitHub URL. Only the installer worker waits for completion, never the UI.
final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: URL
    private let configuration: URLSessionConfiguration
    private let total: Int64
    private let engine: EngineDescriptor
    private let report: Reporter
    private let completed = DispatchSemaphore(value: 0)
    private var output: FileHandle?
    private var received: Int64
    private var failure: Error?
    private var nextUpdate = Date.distantPast

    /// `configuration` is the session's, which a test gives a stub protocol.
    init(_ file: URL, total: Int64, engine: EngineDescriptor, report: Reporter,
         configuration: URLSessionConfiguration = .ephemeral) {
        self.file = file
        self.configuration = configuration
        self.total = total
        self.engine = engine
        self.report = report
        received = file.size
    }

    func receive(_ request: URLRequest) throws {
        configuration.timeoutIntervalForResource = 60 * 60
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        session.dataTask(with: request).resume()
        completed.wait()
        if let failure { throw failure }
        if received != total { throw Failure("The transfer stopped at \(received) of \(total) bytes.") }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            // Checked on the final URL, after redirects: the checksum only guards the bytes.
            guard let host = http.url?.host, engine.allowsDownload(from: host) else {
                throw Failure("The download came from an unexpected server.")
            }
            report.log("HTTP \(http.statusCode)")
            switch http.statusCode {
            case 200: received = 0
            case 206:
                guard http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(received)-") == true else {
                    throw Failure("Unexpected download range.")
                }
            case 416:
                try Files.removeFile(file)
                throw Failure("The server could not resume this download.")
            default: throw Failure("The server returned HTTP \(http.statusCode).")
            }
            let fd = open(file.path, O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw Failure("Cannot write \(file.path).") }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            output = handle
            try handle.truncate(atOffset: UInt64(received))
            try handle.seek(toOffset: UInt64(received))
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard received + Int64(data.count) <= total else { throw Failure("The download is larger than expected.") }
            try output?.write(contentsOf: data)
            received += Int64(data.count)
            if Date() >= nextUpdate || received == total {
                report.send(.download(received, total))
                nextUpdate = Date().addingTimeInterval(0.2)
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do { try output?.close() } catch { failure = error }
        failure = failure ?? error
        completed.signal()
    }
}
