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

    func download(request: URLRequest, to destinationURL: URL) async throws -> (URL, URLResponse) {
        guard request.url?.scheme?.lowercased() == "https" else {
            throw UpdateInstallError.invalidDownloadURL
        }
        let delegate = PackageDownloadDelegate(maxBytes: maxBytes, destinationURL: destinationURL)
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
    private let lock = NSLock()
    private let maxBytes: Int64
    private let destinationURL: URL
    private var task: URLSessionTask?
    private var outputHandle: FileHandle?
    private var receivedBytes: Int64 = 0
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var failure: Error?
    private var fileError: Error?
    private var redirectCount = 0

    init(maxBytes: Int64, destinationURL: URL) {
        self.maxBytes = maxBytes
        self.destinationURL = destinationURL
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
            lock.lock()
            outputHandle = handle
            lock.unlock()
            completionHandler(.allow)
        } catch {
            lock.withLock { fileError = error }
            completionHandler(.cancel)
        }
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let shouldCancel = shouldCancelAfterWriting(data)
        if shouldCancel { dataTask.cancel() }
    }

    private func shouldCancelAfterWriting(_ data: Data) -> Bool {
        lock.withLock {
            guard failure == nil, fileError == nil, let outputHandle else { return false }
            let count = Int64(data.count)
            guard count <= maxBytes - receivedBytes else {
                failure = UpdateInstallError.packageTooLarge
                return true
            }
            do {
                try outputHandle.write(contentsOf: data)
                receivedBytes += count
                return false
            } catch {
                fileError = error
                return true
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
        continuation?.resume(with: result)
    }
}
