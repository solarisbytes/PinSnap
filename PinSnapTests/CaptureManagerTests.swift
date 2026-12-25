import AppKit
@testable import PinSnap
import Testing

@MainActor
private final class MockPermissionService: ScreenCapturePermissionProviding {
    var isGranted: Bool
    private(set) var requestAccessCallCount = 0

    init(isGranted: Bool) {
        self.isGranted = isGranted
    }

    @discardableResult
    func requestAccess() -> Bool {
        requestAccessCallCount += 1
        return isGranted
    }

    func openSystemSettings() -> Bool {
        false
    }
}

private actor SaveLatch {
    private var released = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func release() {
        released = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }

    func waitUntilReleased() async {
        if released { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }
}

private actor ControlledCaptureService: ScreenCapturing {
    enum Outcome: Sendable {
        case image(Int, Int)
        case failure
    }

    private(set) var captureCallCount = 0
    private var pendingContinuation: CheckedContinuation<CGImage, Error>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var immediateOutcome: Outcome?

    func setImmediateOutcome(_ outcome: Outcome?) {
        immediateOutcome = outcome
    }

    func waitUntilStarted() async {
        if pendingContinuation != nil { return }
        await withCheckedContinuation { continuation in
            startedContinuation = continuation
        }
    }

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        captureCallCount += 1
        if let immediateOutcome {
            switch immediateOutcome {
            case let .image(width, height):
                return try makeImage(width: width, height: height)
            case .failure:
                throw NSError(domain: "PinSnapTests", code: 1)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            pendingContinuation = continuation
            startedContinuation?.resume()
            startedContinuation = nil
        }
    }

    func resumeWithImage(width: Int = 100, height: Int = 100) throws {
        let image = try makeImage(width: width, height: height)
        pendingContinuation?.resume(returning: image)
        pendingContinuation = nil
    }

    func resumeWithError() {
        pendingContinuation?.resume(throwing: NSError(domain: "PinSnapTests", code: 2))
        pendingContinuation = nil
    }

    private func makeImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 128, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
    }
}

@MainActor
struct CaptureManagerTests {
    private func makePasteboardService() -> PasteboardService {
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.\(UUID().uuidString)"))
        return PasteboardService(pasteboard: pasteboard)
    }

    private func makeHeadlessCaptureManager(
        permission: ScreenCapturePermissionProviding,
        capture: ScreenCapturing,
        pasteboard: PasteboardService? = nil
    ) -> CaptureManager {
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let manager = CaptureManager(
            permissionService: permission,
            screenCaptureService: capture,
            pasteboardService: pasteboard ?? makePasteboardService(),
            pinManager: pinManager
        )
        manager.ordersOverlayFront = false
        manager.screenSnapshotProvider = {
            CaptureScreenSnapshot(
                frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                scale: 1,
                displayID: CGMainDisplayID()
            )
        }
        return manager
    }

    @Test("未授权时先回调引导弹窗且不提前触发系统权限请求，不启动截图")
    func permissionDeniedStopsBeforeCapture() async {
        let permission = MockPermissionService(isGranted: false)
        let capture = ControlledCaptureService()
        let manager = makeHeadlessCaptureManager(permission: permission, capture: capture)
        var deniedCount = 0
        manager.onPermissionDenied = { deniedCount += 1 }

        manager.startCapture()
        #expect(permission.requestAccessCallCount == 0)
        #expect(deniedCount == 1)
        #expect(!manager.isCapturingTransition)
        #expect(await capture.captureCallCount == 0)

        manager.recaptureLastRegion(action: .copy)
        #expect(permission.requestAccessCallCount == 0)
        #expect(deniedCount == 2)
        #expect(!manager.isCapturingTransition)
        #expect(await capture.captureCallCount == 0)
    }

    @Test("异步截图期间取消后旧请求晚到成功或抛非取消错误均不弹窗或建会话")
    func cancelRaceSuppressesLateResultAndError() async throws {
        let permission = MockPermissionService(isGranted: true)
        let capture = ControlledCaptureService()
        let manager = makeHeadlessCaptureManager(permission: permission, capture: capture)
        var errorMessages: [String] = []
        manager.onCaptureError = { errorMessages.append($0) }

        // 1. 取消后旧请求返回图像：不应弹出遮罩。
        manager.startCapture()
        #expect(manager.isCapturingTransition)
        manager.startCapture() // 重复触发应被忽略
        await capture.waitUntilStarted()
        #expect(await capture.captureCallCount == 1)

        manager.cancelActiveSession()
        #expect(!manager.isCapturingTransition)
        try await capture.resumeWithImage()
        await Task.yield()
        await Task.yield()
        #expect(manager.activeSession == nil)
        #expect(errorMessages.isEmpty)

        // 2. 取消后旧请求抛出非 CancellationError：不应弹出错误提示。
        manager.startCapture()
        await capture.waitUntilStarted()
        manager.cancelActiveSession()
        await capture.resumeWithError()
        await Task.yield()
        await Task.yield()
        #expect(manager.activeSession == nil)
        #expect(errorMessages.isEmpty)
    }

    @Test("未取消状态下截图抛错会回调错误并复位 transition")
    func captureFailureReportsErrorAndResetsState() async {
        let permission = MockPermissionService(isGranted: true)
        let capture = ControlledCaptureService()
        await capture.setImmediateOutcome(.failure)
        let manager = makeHeadlessCaptureManager(permission: permission, capture: capture)
        var errorMessages: [String] = []
        manager.onCaptureError = { errorMessages.append($0) }

        manager.startCapture()
        _ = await waitUntil { !manager.isCapturingTransition }
        #expect(!manager.isCapturingTransition)
        #expect(manager.activeSession == nil)
        #expect(errorMessages.count == 1)
    }

    @Test("取色结束（非空 hex）不覆盖上次有效选区，无历史选区刷新自动回退普通截图")
    func colorPickDoesNotOverwriteLastRegionAndRecaptureFallbacks() async {
        let permission = MockPermissionService(isGranted: true)
        let capture = ControlledCaptureService()
        await capture.setImmediateOutcome(.image(200, 200))
        let manager = makeHeadlessCaptureManager(permission: permission, capture: capture)

        var statusMessages: [String] = []
        manager.onStatusMessage = { statusMessages.append($0) }

        manager.recaptureLastRegion(action: .copy)
        #expect(statusMessages.contains("尚无历史选区，已开始普通截图"))
        await waitUntil { manager.activeSession != nil }
        guard let session1 = manager.activeSession else {
            Issue.record("期望回退开启普通截图会话")
            return
        }
        session1.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 80, height: 60)
        session1.finish(reason: .copy)
        let recorded = manager.lastRegion
        #expect(recorded != nil)

        manager.startCapture()
        await waitUntil { manager.activeSession != nil }
        guard let session2 = manager.activeSession else {
            Issue.record("期望开启第二个截图会话")
            return
        }
        session2.selectionView.selectionRect = CGRect(x: 50, y: 50, width: 40, height: 40)
        session2.finish(reason: .colorPick("#336699"))
        #expect(manager.lastRegion == recorded)
    }

    @Test("复制为文件后台编码完成后再写剪贴板，连续请求只保留最新结果")
    func asyncFileCopyOnlyWritesLatestRequest() async throws {
        let board = NSPasteboard(name: .init("PinSnapTests.FileCopy.\(UUID().uuidString)"))
        board.setString("original clipboard", forType: .string)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapFileCopyTest-\(UUID().uuidString)", isDirectory: true)
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 5)
        defer { store.cleanupAll() }
        let pasteboard = PasteboardService(pasteboard: board, tempFileStore: store)
        let manager = makeHeadlessCaptureManager(
            permission: MockPermissionService(isGranted: true),
            capture: ControlledCaptureService(),
            pasteboard: pasteboard
        )
        var statuses: [String] = []
        manager.onStatusMessage = { statuses.append($0) }

        try manager.copyImageAsFileAsync(makeSmallImage(value: 40), successMessage: "first")
        try manager.copyImageAsFileAsync(makeSmallImage(value: 200), successMessage: "second")
        _ = await waitUntil {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
            return !statuses.isEmpty && files.count == 1
        }

        #expect(statuses == ["second"])
        let objects = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        let copiedURL = try #require(objects?.first)
        #expect(FileManager.default.fileExists(atPath: copiedURL.path))
        let remaining = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
        #expect(remaining.count == 1)
    }

    @Test("复制为文件编码期间若剪贴板被外部更新则不覆盖，并清理临时 PNG")
    func asyncFileCopyDoesNotOverwriteNewerClipboard() async throws {
        let board = NSPasteboard(name: .init("PinSnapTests.FileCopyStale.\(UUID().uuidString)"))
        board.setString("healthy-original", forType: .string)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapFileStaleTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 5)
        var simulatedChangeCount = 100
        let pasteboard = PasteboardService(
            pasteboard: board,
            tempFileStore: store,
            changeCountProvider: { simulatedChangeCount }
        )
        let manager = CaptureManager(
            permissionService: MockPermissionService(isGranted: true),
            screenCaptureService: ControlledCaptureService(),
            pasteboardService: pasteboard,
            pinManager: PinManager()
        )
        defer {
            store.cleanupAll()
            try? FileManager.default.removeItem(at: tempDir)
        }

        let gate = SaveLatch()
        let producedURL = tempDir.appendingPathComponent("delayed.png")
        var writerStarted = false
        var statuses: [String] = []
        manager.onStatusMessage = { statuses.append($0) }
        manager.temporaryPNGWriter = { _ in
            writerStarted = true
            await gate.waitUntilReleased()
            try? Data([1, 2, 3]).write(to: producedURL)
            return producedURL
        }

        try manager.copyImageAsFileAsync(makeSmallImage(value: 80), successMessage: "should-not-win")
        _ = await waitUntil { writerStarted }
        board.setString("newer-user-copy", forType: .string)
        simulatedChangeCount += 1
        await gate.release()
        _ = await waitUntil { statuses.contains { $0.contains("放弃迟到") } }

        #expect(board.string(forType: .string) == "newer-user-copy")
        #expect(!statuses.contains("should-not-win"))
        #expect(!FileManager.default.fileExists(atPath: producedURL.path))
    }

    @Test("PNG 后台保存期间拦截 F3/贴图重入，取消截图不留下隐藏会话或文件")
    func savingPNGBlocksPinReentryAndCancelFinishesSession() async throws {
        let permission = MockPermissionService(isGranted: true)
        let capture = ControlledCaptureService()
        await capture.setImmediateOutcome(.image(200, 200))
        let manager = makeHeadlessCaptureManager(permission: permission, capture: capture)
        var statuses: [String] = []
        manager.onStatusMessage = { statuses.append($0) }
        let gate = SaveLatch()
        manager.savePNGHandler = { _ in
            await gate.waitUntilReleased()
            return .cancelled
        }

        manager.startCapture()
        _ = await waitUntil { manager.activeSession != nil }
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 50, height: 40)
        session.selectionView.onSavePNG?()
        #expect(session.isSaveInProgress)

        manager.pinCurrentSelection() // 与全局 F3 在会话内的路径一致
        session.finish(reason: .pin)
        #expect(manager.activeSession === session)
        #expect(!session.isFinished)
        #expect(manager.pinManager.items.isEmpty)
        #expect(statuses.contains { $0.contains("正在保存 PNG") })

        let saveTask = manager.savePNGTask
        manager.cancelActiveSession()
        await gate.release()
        await saveTask?.value

        #expect(manager.activeSession == nil)
        #expect(session.isFinished)
        #expect(!session.overlayWindow.isVisible)
        #expect(manager.pinManager.items.isEmpty)
    }

    private func makeSmallImage(value: UInt8) throws -> CGImage {
        var pixels = [UInt8](repeating: value, count: 32 * 32 * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        let context = try #require(CGContext(
            data: &pixels,
            width: 32,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 32 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    @discardableResult
    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }
}
