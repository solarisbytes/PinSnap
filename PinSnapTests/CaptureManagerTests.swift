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

    @Test("未授权时请求权限并回调拒绝引导，不启动截图")
    func permissionDeniedStopsBeforeCapture() async {
        let permission = MockPermissionService(isGranted: false)
        let capture = ControlledCaptureService()
        let manager = CaptureManager(
            permissionService: permission,
            screenCaptureService: capture,
            pasteboardService: makePasteboardService(),
            pinManager: PinManager()
        )
        var deniedCount = 0
        manager.onPermissionDenied = { deniedCount += 1 }

        manager.startCapture()
        #expect(permission.requestAccessCallCount == 1)
        #expect(deniedCount == 1)
        #expect(!manager.isCapturingTransition)
        #expect(await capture.captureCallCount == 0)
    }

    @Test("异步截图期间取消后旧请求晚到成功或抛非取消错误均不弹窗或建会话")
    func cancelRaceSuppressesLateResultAndError() async throws {
        let permission = MockPermissionService(isGranted: true)
        let capture = ControlledCaptureService()
        let manager = CaptureManager(
            permissionService: permission,
            screenCaptureService: capture,
            pasteboardService: makePasteboardService(),
            pinManager: PinManager()
        )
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
        let manager = CaptureManager(
            permissionService: permission,
            screenCaptureService: capture,
            pasteboardService: makePasteboardService(),
            pinManager: PinManager()
        )
        var errorMessages: [String] = []
        manager.onCaptureError = { errorMessages.append($0) }

        manager.startCapture()
        for _ in 0 ..< 5 where manager.isCapturingTransition {
            await Task.yield()
        }
        #expect(!manager.isCapturingTransition)
        #expect(manager.activeSession == nil)
        #expect(errorMessages.count == 1)
    }
}
