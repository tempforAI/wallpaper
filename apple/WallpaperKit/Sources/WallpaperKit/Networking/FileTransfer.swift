import Foundation

/// Delegate-based file transfers with progress reporting.
/// Used for presigned uploads (`PUT upload_url`) and asset downloads.
public enum FileTransfer {
    /// Downloads `url` to `destination` (replacing an existing file).
    /// `progress` receives a fraction in 0...1 when the size is known.
    public static func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = TransferDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await delegate.run(task)
    }

    /// Uploads the file with the given request (method and headers already set).
    public static func upload(request: URLRequest, fileURL: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = TransferDelegate(destination: nil, progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.uploadTask(with: request, fromFile: fileURL)
        try await delegate.run(task)
    }
}

final class TransferDelegate: NSObject, URLSessionDownloadDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private let destination: URL?
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionTask?
    private var fileError: Error?
    private var finished = false

    init(destination: URL?, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func run(_ task: URLSessionTask) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.sync {
                    self.continuation = continuation
                    self.task = task
                }
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        let task = lock.sync { self.task }
        task?.cancel()
    }

    private func finish(_ error: Error?) {
        let taken: CheckedContinuation<Void, Error>? = lock.sync {
            guard !finished else { return nil }
            finished = true
            let pending = self.continuation
            self.continuation = nil
            return pending
        }
        guard let continuation = taken else { return }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    private static func statusError(for task: URLSessionTask) -> APIError? {
        guard let http = task.response as? HTTPURLResponse else { return nil }
        guard !(200..<300).contains(http.statusCode) else { return nil }
        return .http(status: http.statusCode, code: APIError.defaultCode(for: http.statusCode), message: "")
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let error = Self.statusError(for: downloadTask) {
            lock.sync { fileError = error }
            return
        }
        guard let destination else { return }
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            // The temporary file is deleted when this method returns, so move it now.
            try fileManager.moveItem(at: location, to: destination)
        } catch {
            lock.sync { fileError = error }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    // MARK: URLSessionTaskDelegate

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        progress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                finish(CancellationError())
            } else if let urlError = error as? URLError {
                finish(APIError.network(code: urlError.code.rawValue, message: urlError.localizedDescription))
            } else {
                finish(error)
            }
            return
        }
        let storedError = lock.sync { fileError }
        if let storedError {
            finish(storedError)
            return
        }
        if let statusError = Self.statusError(for: task) {
            finish(statusError)
            return
        }
        progress(1)
        finish(nil)
    }
}
