import CryptoKit
import Foundation
import Testing
@testable import StoreCore

/// Answers requests without a network.
private final class Stub: URLProtocol, @unchecked Sendable {
    static let body = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        if path == "/slow" { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: path == "/ok" ? 200 : 404, httpVersion: nil, headerFields: ["Content-Length": "\(Self.body.count)"])!, cacheStoragePolicy: .notAllowed)
        for start in stride(from: 0, to: Self.body.count, by: 100_000) { client?.urlProtocol(self, didLoad: Self.body[start..<min(start + 100_000, Self.body.count)]) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.timeLimit(.minutes(1))) struct DownloadTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "store-download-\(UUID().uuidString)")
    private var stubbed: URLSessionConfiguration { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Stub.self]; return c }
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    @Test func theFileOnDiskIsTheDownload() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "f"), (seen, note) = AsyncStream.makeStream(of: Int.self)
        try await Download.fetch(URL(string: "https://x.example/ok")!, to: file, configuration: stubbed) { note.yield($0) }
        note.finish()
        var all: [Int] = []
        for await p in seen { all.append(p) }
        #expect(all.last == 100 && all == all.sorted() && Set(all).count == all.count)
        #expect(try Data(contentsOf: file) == Stub.body)
        let sum = SHA256.hash(data: Stub.body).map { String(format: "%02x", $0) }.joined()
        #expect(try Download.verify(file, Release(sha256: sum.uppercased(), size: 3_000_000)) == sum)
        #expect(throws: StoreError.self) { try Download.verify(file, Release(sha256: sum, size: 3_000_001)) }
    }
    @Test func anErrorPageIsNotADownload() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "f")
        await #expect(throws: StoreError("Download failed (HTTP 404).")) { try await Download.fetch(URL(string: "https://x.example/missing")!, to: file, configuration: stubbed) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
    @Test func aDownloadCanBeStopped() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "f"), setup = stubbed
        let task = Task { try await Download.fetch(URL(string: "https://x.example/slow")!, to: file, configuration: setup) { _ in } }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
    @Test func aDownloadStoppedBeforeItBeganStillEnds() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "f"), setup = stubbed
        for _ in 0..<200 {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await Download.fetch(URL(string: "https://x.example/slow")!, to: file, configuration: setup) { _ in }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }
}
