import CryptoKit
import Foundation

/// An error whose text is for the person at the Mac.
public struct StoreError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Download {
    /// Saves `url` as `file`, reporting whole percentages. Cancelling the task stops it.
    public static func fetch(_ url: URL, to file: URL, expected: Int64? = nil, configuration: URLSessionConfiguration = .ephemeral,
                             progress: @escaping @Sendable (Int) -> Void) async throws {
        let job = Job(file, expected, progress)
        let session = URLSession(configuration: configuration, delegate: job, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { job.start(task, $0) }
        } onCancel: { task.cancel() }
    }

    /// Checks the file on disk against the catalog, and returns its SHA-256.
    @discardableResult public static func verify(_ file: URL, _ release: Release) throws -> String {
        guard let expected = release.sha256?.lowercased(), !expected.isEmpty else {
            throw StoreError("The store lists no checksum for this file, so it was not installed.")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256(), size: Int64 = 0
        while let part = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 20) }), !part.isEmpty {
            hash.update(data: part)
            size += Int64(part.count)
        }
        if let whole = release.size, whole > 0, size != whole {
            throw StoreError("The download was incomplete (\(size) of \(whole) bytes). Try again.")
        }
        let sum = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard sum == expected else { throw StoreError("The downloaded file didn't match the store's checksum, so it was not installed.") }
        return sum
    }
}

/// One download. The session calls it on one serial queue. A task stopped before it began may end before `start`.
private final class Job: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let file: URL, expected: Int64?, progress: @Sendable (Int) -> Void
    private var failure: (any Error)?, last = -1
    private let lock = NSLock()
    private var answer: CheckedContinuation<Void, any Error>?, result: Result<Void, any Error>?

    init(_ file: URL, _ expected: Int64?, _ progress: @escaping @Sendable (Int) -> Void) { self.file = file; self.expected = expected; self.progress = progress }
    func start(_ task: URLSessionDownloadTask, _ answer: CheckedContinuation<Void, any Error>) {
        let early = lock.withLock { if result == nil { self.answer = answer }; return result }
        if let early { answer.resume(with: early) } else { task.resume() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten got: Int64, totalBytesExpectedToWrite whole: Int64) {
        let whole = whole > 0 ? whole : expected ?? 0
        guard whole > 0 else { return }
        let percent = Int(min(100, got * 100 / whole))
        if percent != last { last = percent; progress(percent) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 { throw StoreError("Download failed (HTTP \(status)).") }
            try FileManager.default.moveItem(at: location, to: file) // the file is gone once this returns
        } catch { failure = error }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let end: Result<Void, any Error> = if let error = failure ?? error {
            .failure((error as? URLError)?.code == .cancelled ? CancellationError() : error)
        } else { .success(()) }
        let waiting = lock.withLock { result = end; defer { answer = nil }; return answer }
        waiting?.resume(with: end)
    }
}
