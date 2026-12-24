import AppKit
import OSLog

@MainActor
final class CaptureManager {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "Capture"
    )
    private let permissionService: ScreenCapturePermissionProviding
    private let screenCaptureService: ScreenCapturing
    private let pasteboardService: PasteboardService
    private let pinManager: PinManager

    private(set) var activeSession: CaptureSession?
    private(set) var isCapturingTransition = false
    private var captureTask: Task<Void, Never>?
    private var captureRequestID: UInt64 = 0
    private var previousFrontmostApp: NSRunningApplication?

    /// 由 App 层注入，用于无权限时展示授权引导或截图失败提示。
    var onPermissionDenied: (() -> Void)?
    var onCaptureError: ((String) -> Void)?

    init(
        permissionService: ScreenCapturePermissionProviding,
        screenCaptureService: ScreenCapturing,
        pasteboardService: PasteboardService,
        pinManager: PinManager
    ) {
        self.permissionService = permissionService
        self.screenCaptureService = screenCaptureService
        self.pasteboardService = pasteboardService
        self.pinManager = pinManager
    }

    func startCapture() {
        // 默认“忽略重复触发”：已有会话或正在异步截图时均不叠加会话。
        guard activeSession == nil, !isCapturingTransition else {
            logger.info("忽略重复截图触发")
            return
        }
        guard permissionService.isGranted else {
            permissionService.requestAccess()
            onPermissionDenied?()
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first
        else {
            onCaptureError?("未找到可用显示器。")
            return
        }
        let screenFrame = screen.frame
        let scale = screen.backingScaleFactor
        let pixelSize = CGSize(width: screenFrame.width * scale, height: screenFrame.height * scale)
        guard let displayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            onCaptureError?("无法识别当前显示器。")
            return
        }
        let displayID = displayNumber.uint32Value
        performCapture(displayID: displayID, screenFrame: screenFrame, pixelSize: pixelSize)
    }

    private func performCapture(displayID: CGDirectDisplayID, screenFrame: CGRect, pixelSize: CGSize) {
        previousFrontmostApp = NSWorkspace.shared.frontmostApplication
        isCapturingTransition = true
        captureRequestID &+= 1
        let requestID = captureRequestID
        captureTask = Task { [weak self, screenCaptureService] in
            guard let self else { return }
            defer {
                if self.captureRequestID == requestID {
                    self.isCapturingTransition = false
                    self.captureTask = nil
                }
            }
            do {
                let image = try await PerformanceSignpost.measureAsync("CaptureScreen") {
                    try await screenCaptureService.captureFullScreen(
                        displayID: displayID,
                        pixelSize: pixelSize
                    )
                }
                guard !Task.isCancelled, captureRequestID == requestID, activeSession == nil else { return }
                presentSession(screenFrame: screenFrame, image: image)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, captureRequestID == requestID else { return }
                previousFrontmostApp = nil
                logger.error("截图失败: \(error.localizedDescription, privacy: .public)")
                onCaptureError?("截图失败，请确认屏幕录制权限已开启后重试。")
            }
        }
    }

    func pinCurrentSelection() {
        activeSession?.finish(reason: .pin)
    }

    func cancelActiveSession() {
        captureRequestID &+= 1
        captureTask?.cancel()
        captureTask = nil
        isCapturingTransition = false
        if let activeSession {
            activeSession.finish(reason: .cancel)
        } else {
            previousFrontmostApp = nil
        }
    }

    private func presentSession(screenFrame: CGRect, image: CGImage) {
        let session = CaptureSession(screenFrame: screenFrame, image: image)
        session.onFinish = { [weak self] finishedSession, reason in
            self?.handleSessionFinish(finishedSession, reason: reason)
        }
        activeSession = session
        session.start()
    }

    private func handleSessionFinish(_ session: CaptureSession, reason: CaptureSession.FinishReason) {
        guard activeSession === session else { return }
        // 先完成裁剪与导出，再释放会话，确保 Pin/剪贴板不持有整屏原图。
        switch reason {
        case .cancel:
            break
        case .copy, .pin:
            exportSelection(from: session, reason: reason)
        }
        session.onFinish = nil
        activeSession = nil
        captureTask = nil
        restorePreviousAppFocus()
    }

    private func exportSelection(from session: CaptureSession, reason: CaptureSession.FinishReason) {
        guard let cropped = session.croppedImage(), let globalRect = session.selectionGlobalRect() else {
            onCaptureError?("无法生成选区图像，请重新框选后重试。")
            return
        }
        if reason == .copy {
            if !pasteboardService.writeImage(cropped, pointSize: globalRect.size) {
                onCaptureError?("写入剪贴板失败，请重试。")
            }
        } else if reason == .pin {
            pinManager.addPin(image: cropped, frame: globalRect)
        }
    }

    private func restorePreviousAppFocus() {
        let app = previousFrontmostApp
        if let app, !app.isTerminated, app.bundleIdentifier != Bundle.main.bundleIdentifier {
            app.activate()
        } else {
            NSApp.deactivate()
        }
        previousFrontmostApp = nil
    }
}
