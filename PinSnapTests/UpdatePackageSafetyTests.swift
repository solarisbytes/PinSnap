import Foundation
@testable import PinSnap
import Testing

@MainActor
struct UpdatePackageSafetyTests {
    @Test("声明 Content-Length 超限在正文传输前取消，不生成目标文件")
    func contentLengthLimitCancelsEarly() async throws {
        let recorder = DownloadStreamRecorder(chunkBytes: 4096, maxChunks: 100_000, finishImmediately: true)
        let request = try makeRequest(recorder: recorder, contentLength: 100_000)
        let destination = try temporaryDestination()
        defer { try? FileManager.default.removeItem(at: destination.deletingLastPathComponent()) }

        let downloader = BoundedPackageDownloader(
            configuration: protocolConfiguration(),
            maxBytes: 16 * 1024
        )
        await expectDownloadError(.packageTooLarge) {
            _ = try await downloader.download(request: request, to: destination)
        }
        #expect(await recorder.waitForStop())
        #expect(recorder.sentChunkCount < 100_000)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("无 Content-Length 的分块响应超过上限时立即中止流并清理目标")
    func chunkedStreamStopsAtByteLimit() async throws {
        let recorder = DownloadStreamRecorder(chunkBytes: 4096, maxChunks: 100_000, finishImmediately: true)
        let request = try makeRequest(recorder: recorder, contentLength: nil)
        let destination = try temporaryDestination()
        defer { try? FileManager.default.removeItem(at: destination.deletingLastPathComponent()) }

        let downloader = BoundedPackageDownloader(
            configuration: protocolConfiguration(),
            maxBytes: 16 * 1024
        )
        await expectDownloadError(.packageTooLarge) {
            _ = try await downloader.download(request: request, to: destination)
        }
        #expect(await recorder.waitForStop())
        #expect(recorder.sentChunkCount < 100_000)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("正常分块 HTTPS 下载完整落盘并返回响应与目标文件")
    func boundedDownloadHappyPath() async throws {
        let recorder = DownloadStreamRecorder(chunkBytes: 4096, maxChunks: 3, finishImmediately: true)
        let request = try makeRequest(recorder: recorder, contentLength: 12 * 1024)
        let destination = try temporaryDestination()
        defer { try? FileManager.default.removeItem(at: destination.deletingLastPathComponent()) }

        let downloader = BoundedPackageDownloader(configuration: protocolConfiguration(), maxBytes: 64 * 1024)
        let (fileURL, response) = try await downloader.download(request: request, to: destination)
        #expect(fileURL == destination)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(try Data(contentsOf: destination).count == 12 * 1024)
        #expect(recorder.sentChunkCount == 3)
    }

    @Test("调用方取消挂起下载会取消底层任务并触发流 stopLoading")
    func callerCancellationStopsStream() async throws {
        let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
        let recorder = DownloadStreamRecorder(
            chunkBytes: 1024,
            maxChunks: 1,
            finishImmediately: false,
            onFirstChunk: { startedContinuation.yield() }
        )
        let request = try makeRequest(recorder: recorder, contentLength: nil)
        let destination = try temporaryDestination()
        defer { try? FileManager.default.removeItem(at: destination.deletingLastPathComponent()) }

        let downloader = BoundedPackageDownloader(configuration: protocolConfiguration(), maxBytes: 64 * 1024)
        let task = Task {
            try await downloader.download(request: request, to: destination)
        }
        for await _ in startedStream { break }
        task.cancel()
        let result = await task.result
        guard case let .failure(error) = result else {
            Issue.record("取消下载不应成功")
            return
        }
        #expect(error is CancellationError || (error as NSError).code == NSURLErrorCancelled)
        #expect(await recorder.waitForStop())
    }

    @Test("外部工具在超时或被取消时终止子进程，不让调用方无限等待")
    func toolRunnerTimeoutAndCancellation() async throws {
        let timeoutStart = ContinuousClock.now
        do {
            _ = try await UpdateToolRunner.run(executable: "/bin/sleep", arguments: ["30"], timeout: 0.1)
            Issue.record("sleep 应因超时终止")
        } catch let error as UpdateToolRunError {
            #expect(error == .timedOut)
        }
        #expect(timeoutStart.duration(to: ContinuousClock.now) < .seconds(3))

        let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await UpdateToolRunner.run(
                executable: "/bin/sleep",
                arguments: ["30"],
                timeout: 30,
                onStarted: { startedContinuation.yield() }
            )
        }
        for await _ in startedStream { break }
        let cancelStart = ContinuousClock.now
        task.cancel()
        let result = await task.result
        #expect(result.failure is CancellationError)
        #expect(cancelStart.duration(to: ContinuousClock.now) < .seconds(3))
    }

    private func expectDownloadError(
        _ expected: UpdateInstallError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("预期下载错误 \(expected)，但下载成功")
        } catch let error as UpdateInstallError {
            #expect(error == expected)
        } catch {
            Issue.record("非预期下载错误：\(error)")
        }
    }

    private func protocolConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChunkedDownloadURLProtocol.self]
        return configuration
    }

    private func makeRequest(
        recorder: DownloadStreamRecorder,
        contentLength: Int?
    ) throws -> URLRequest {
        guard let url = URL(string: "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/a.zip") else {
            throw UpdateInstallError.invalidDownloadURL
        }
        let request = NSMutableURLRequest(url: url)
        URLProtocol.setProperty(recorder, forKey: DownloadStreamRecorder.propertyKey, in: request)
        URLProtocol.setProperty(NSNumber(value: contentLength ?? -1), forKey: "contentLength", in: request)
        return request as URLRequest
    }

    private func temporaryDestination() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoundedDownloaderTests-\(UUID().uuidString)", isDirectory: true)
        return directory.appendingPathComponent("PinSnap.zip")
    }
}

private extension Result {
    var failure: Error? {
        if case let .failure(error) = self { return error }
        return nil
    }
}

private final class DownloadStreamRecorder: @unchecked Sendable {
    static let propertyKey = "pinsnap.download.recorder"
    private let lock = NSLock()
    private var chunksSent = 0
    private var stopped = false
    private let stopStream: AsyncStream<Void>
    private let stopContinuation: AsyncStream<Void>.Continuation
    let chunkBytes: Int
    let maxChunks: Int
    let finishImmediately: Bool
    let onFirstChunk: (@Sendable () -> Void)?

    init(
        chunkBytes: Int,
        maxChunks: Int,
        finishImmediately: Bool,
        onFirstChunk: (@Sendable () -> Void)? = nil
    ) {
        self.chunkBytes = chunkBytes
        self.maxChunks = maxChunks
        self.finishImmediately = finishImmediately
        self.onFirstChunk = onFirstChunk
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        stopStream = stream
        stopContinuation = continuation
    }

    func nextChunkSize() -> Int? {
        lock.withLock {
            guard !stopped, chunksSent < maxChunks else { return nil }
            chunksSent += 1
            return chunkBytes
        }
    }

    func shouldFinishNormally() -> Bool {
        lock.withLock { !stopped && finishImmediately }
    }

    func markStopped() {
        lock.withLock {
            stopped = true
        }
        stopContinuation.yield()
    }

    func waitForStop() async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in self.stopStream { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    var sentChunkCount: Int {
        lock.withLock { chunksSent }
    }
}

private final class ChunkedDownloadURLProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool {
        URLProtocol.property(forKey: DownloadStreamRecorder.propertyKey, in: request) != nil
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let recorder = URLProtocol.property(
                  forKey: DownloadStreamRecorder.propertyKey,
                  in: request
              ) as? DownloadStreamRecorder,
              let client else { return }
        let contentLength = (URLProtocol.property(forKey: "contentLength", in: request) as? NSNumber)?.intValue ?? -1
        let headers = contentLength > 0 ? ["Content-Length": String(contentLength)] : nil
        guard let response = HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"),
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) else { return }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        pumpNextChunk(recorder: recorder, client: client)
    }

    private func pumpNextChunk(recorder: DownloadStreamRecorder, client: URLProtocolClient) {
        guard let size = recorder.nextChunkSize() else {
            if recorder.shouldFinishNormally() { client.urlProtocolDidFinishLoading(self) }
            return
        }
        client.urlProtocol(self, didLoad: Data(count: size))
        if recorder.sentChunkCount == 1 { recorder.onFirstChunk?() }
        DispatchQueue.global().async { [weak self, weak recorder] in
            guard let self, let recorder else { return }
            pumpNextChunk(recorder: recorder, client: client)
        }
    }

    override func stopLoading() {
        guard let recorder = URLProtocol.property(
            forKey: DownloadStreamRecorder.propertyKey,
            in: request
        ) as? DownloadStreamRecorder else { return }
        recorder.markStopped()
    }
}
