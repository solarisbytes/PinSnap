import Foundation

nonisolated struct BoundedPackageDownloader: Sendable {
    private let configuration: URLSessionConfiguration
    private let maxBytes: Int64

    init(configuration: URLSessionConfiguration? = nil, maxBytes: Int64 = UpdateInstaller.maxPackageByteCount) {
        if let configuration {
            self.configuration = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        } else {
            self.configuration = Self.makeDefaultConfiguration()
        }
        self.maxBytes = maxBytes
    }

    private static func makeDefaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 10 * 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        return configuration
    }

    func download(
        request: URLRequest,
        to destinationURL: URL,
        onProgress: (@Sendable (UpdateDownloadProgress) -> Void)? = nil
    ) async throws -> (URL, URLResponse) {
        guard request.url?.scheme?.lowercased() == "https" else {
            throw UpdateInstallError.invalidDownloadURL
        }
        let delegate = PackageDownloadDelegate(
            maxBytes: maxBytes,
            destinationURL: destinationURL,
            onProgress: onProgress
        )
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(request: request, session: session, continuation: continuation)
            }
        } onCancel: {
            delegate.cancelFromCaller()
        }
    }
}

/// Streams directly to the destination file via dataTask and cancels immediately when response headers or cumulative
/// bytes exceed limits. All mutable state is protected by a lock.
private final class PackageDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let progressReportInterval: Int64 = 64 * 1024

    private let lock = NSLock()
    private let maxBytes: Int64
    private let destinationURL: URL
    private let onProgress: (@Sendable (UpdateDownloadProgress) -> Void)?
    private var task: URLSessionTask?
    private var outputHandle: FileHandle?
    private var receivedBytes: Int64 = 0
    private var totalBytes: Int64?
    private var lastReportedBytes: Int64 = 0
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var failure: Error?
    private var fileError: Error?
    private var redirectCount = 0

    init(
        maxBytes: Int64,
        destinationURL: URL,
        onProgress: (@Sendable (UpdateDownloadProgress) -> Void)?
    ) {
        self.maxBytes = maxBytes
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        super.init()
    }

    func start(
        request: URLRequest,
        session: URLSession,
        continuation: CheckedContinuation<(URL, URLResponse), Error>
    ) {
        let dataTask = session.dataTask(with: request)
        let alreadyCancelled: Bool = lock.withLock {
            self.continuation = continuation
            task = dataTask
            return failure is CancellationError
        }
        if alreadyCancelled { dataTask.cancel() } else { dataTask.resume() }
    }

    func cancelFromCaller() {
        let taskToCancel: URLSessionTask? = lock.withLock {
            if failure == nil { failure = CancellationError() }
            return task
        }
        taskToCancel?.cancel()
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let allowRedirect: Bool = lock.withLock {
            redirectCount += 1
            return redirectCount <= 10
                && request.url?.scheme?.lowercased() == "https"
                && request.url?.user == nil
                && request.url?.password == nil
        }
        completionHandler(allowRedirect ? request : nil)
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        if response.expectedContentLength > maxBytes {
            lock.withLock {
                if failure == nil { failure = UpdateInstallError.packageTooLarge }
            }
            completionHandler(.cancel)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: destinationURL)
            let expectedTotal = response.expectedContentLength > 0 ? response.expectedContentLength : nil
            lock.lock()
            outputHandle = handle
            totalBytes = expectedTotal
            lock.unlock()
            completionHandler(.allow)
            onProgress?(UpdateDownloadProgress(downloadedBytes: 0, totalBytes: expectedTotal))
        } catch {
            lock.withLock { fileError = error }
            completionHandler(.cancel)
        }
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let outcome = writeChunk(data)
        if let progress = outcome.progress { onProgress?(progress) }
        if outcome.cancel { dataTask.cancel() }
    }

    private func writeChunk(_ data: Data) -> (cancel: Bool, progress: UpdateDownloadProgress?) {
        lock.withLock {
            guard failure == nil, fileError == nil, let outputHandle else { return (false, nil) }
            let count = Int64(data.count)
            guard count <= maxBytes - receivedBytes else {
                failure = UpdateInstallError.packageTooLarge
                return (true, nil)
            }
            do {
                try outputHandle.write(contentsOf: data)
                receivedBytes += count
                let downloaded = receivedBytes
                let total = totalBytes
                let reachedTotal = total.map { downloaded >= $0 } ?? false
                guard reachedTotal || downloaded - lastReportedBytes >= Self.progressReportInterval else {
                    return (false, nil)
                }
                lastReportedBytes = downloaded
                return (
                    false,
                    UpdateDownloadProgress(downloadedBytes: downloaded, totalBytes: total)
                )
            } catch {
                fileError = error
                return (true, nil)
            }
        }
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<(URL, URLResponse), Error>
        let handle = lock.withLock { () -> FileHandle? in
            let handle = outputHandle
            outputHandle = nil
            return handle
        }
        let savedFailure = lock.withLock { failure }
        let savedFileError = lock.withLock { fileError }
        let finalProgress = lock.withLock { () -> UpdateDownloadProgress? in
            guard savedFailure == nil, savedFileError == nil, error == nil, task.response != nil,
                  receivedBytes > lastReportedBytes
            else { return nil }
            lastReportedBytes = receivedBytes
            return UpdateDownloadProgress(downloadedBytes: receivedBytes, totalBytes: totalBytes)
        }
        let continuation = lock.withLock { () -> CheckedContinuation<(URL, URLResponse), Error>? in
            let continuation = self.continuation
            self.continuation = nil
            return continuation
        }
        if let handle { try? handle.close() }
        if let savedFailure {
            result = .failure(savedFailure)
        } else if let savedFileError {
            result = .failure(savedFileError)
        } else if let error {
            result = .failure(error)
        } else if let response = task.response {
            result = .success((destinationURL, response))
        } else {
            result = .failure(UpdateInstallError.invalidDownloadResponse)
        }
        if case .failure = result { try? FileManager.default.removeItem(at: destinationURL) }
        if let finalProgress { onProgress?(finalProgress) }
        continuation?.resume(with: result)
    }
}
