import AppKit
import OSLog

struct LastCaptureRegion: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let globalAppKitRect: CGRect
}

enum LastRegionAction: Sendable {
    case copy
    case pin
}

@MainActor
final class CaptureManager {
    let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "Capture"
    )
    let permissionService: ScreenCapturePermissionProviding
    let screenCaptureService: ScreenCapturing
    let pasteboardService: PasteboardService
    let pinManager: PinManager
    let ocrService: OCRService
    let barcodeService: BarcodeService
    let scrollCaptureCoordinator: ScrollCaptureCoordinator
    private let imageSaveService: ImageSaveService

    private(set) var activeSession: CaptureSession?
    var isCapturingTransition = false
    var hasActiveSession: Bool {
        activeSession != nil || scrollCaptureCoordinator.isActive
    }

    private(set) var lastRegion: LastCaptureRegion?
    var activeDisplayID: CGDirectDisplayID?
    var pendingAutoOCR = false
    var captureTask: Task<Void, Never>?
    var ocrTask: Task<Void, Never>?
    var barcodeTask: Task<Void, Never>?
    var captureRequestID: UInt64 = 0
    var ocrRequestID: UInt64 = 0
    var barcodeRequestID: UInt64 = 0
    private var previousFrontmostApp: NSRunningApplication?

    var isMagnifierEnabled = true
    var isWindowSnappingEnabled = false
    var isCopyAsFileEnabled = false

    /// 由 App 层注入，用于无权限时展示授权引导或截图失败提示。
    var onPermissionDenied: (() -> Void)?
    var onCaptureError: ((String) -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onBarcodeWebURLDetected: ((URL) -> Void)?

    init(
        permissionService: ScreenCapturePermissionProviding,
        screenCaptureService: ScreenCapturing,
        pasteboardService: PasteboardService,
        pinManager: PinManager,
        ocrService: OCRService = OCRService(),
        barcodeService: BarcodeService = BarcodeService(),
        imageSaveService: ImageSaveService = ImageSaveService()
    ) {
        self.permissionService = permissionService
        self.screenCaptureService = screenCaptureService
        self.pasteboardService = pasteboardService
        self.pinManager = pinManager
        self.ocrService = ocrService
        self.barcodeService = barcodeService
        self.imageSaveService = imageSaveService
        scrollCaptureCoordinator = ScrollCaptureCoordinator(
            screenCaptureService: screenCaptureService,
            pasteboardService: pasteboardService,
            pinManager: pinManager,
            imageSaveService: imageSaveService
        )
        scrollCaptureCoordinator.onStatusMessage = { [weak self] message in
            self?.onStatusMessage?(message)
        }
        scrollCaptureCoordinator.onError = { [weak self] message in
            // 滚动会话进行中面板仍可见，错误用非模态 toast + 面板状态呈现，避免 NSAlert 模态打断与层级问题。
            self?.onStatusMessage?(message)
        }
    }

    func startCapture() {
        startCapture(autoOCR: false)
    }

    func startCaptureForOCR() {
        startCapture(autoOCR: true)
    }

    private func startCapture(autoOCR: Bool) {
        // 默认“忽略重复触发”：已有会话或正在异步截图时均不叠加会话。
        guard !hasActiveSession, !isCapturingTransition else {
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
        pendingAutoOCR = autoOCR
        activeDisplayID = displayID
        let candidates: [CGRect]
        if isWindowSnappingEnabled {
            let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY
            candidates = WindowSnappingService.currentScreenCandidates(
                screenFrame: screenFrame,
                primaryMaxY: primaryMaxY
            )
        } else {
            candidates = []
        }
        performCapture(
            displayID: displayID,
            screenFrame: screenFrame,
            pixelSize: pixelSize,
            windowCandidates: candidates
        )
    }

    private func performCapture(
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        pixelSize: CGSize,
        windowCandidates: [CGRect]
    ) {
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
                presentSession(screenFrame: screenFrame, image: image, windowCandidates: windowCandidates)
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
        activeSession?.selectionView.commitActiveTextIfNeeded()
        activeSession?.finish(reason: .pin)
    }

    func cancelActiveSession() {
        captureRequestID &+= 1
        captureTask?.cancel()
        captureTask = nil
        ocrTask?.cancel()
        ocrTask = nil
        barcodeTask?.cancel()
        barcodeTask = nil
        isCapturingTransition = false
        scrollCaptureCoordinator.cancel()
        if let activeSession {
            activeSession.finish(reason: .cancel)
        } else {
            previousFrontmostApp = nil
        }
    }

    private func presentSession(screenFrame: CGRect, image: CGImage, windowCandidates: [CGRect]) {
        let session = CaptureSession(
            screenFrame: screenFrame,
            image: image,
            magnifierEnabled: isMagnifierEnabled,
            windowCandidates: windowCandidates
        )
        session.onFinish = { [weak self] finishedSession, reason in
            self?.handleSessionFinish(finishedSession, reason: reason)
        }
        session.onRequestSavePNG = { [weak self] currentSession in
            self?.handleSavePNG(from: currentSession)
        }
        session.onRequestOCR = { [weak self] currentSession in
            self?.handleOCR(from: currentSession)
        }
        session.onRequestBarcode = { [weak self] currentSession in
            self?.handleBarcode(from: currentSession)
        }
        session.onRequestScrollCapture = { [weak self] currentSession in
            self?.handleScrollCaptureRequest(from: currentSession)
        }
        activeSession = session
        if pendingAutoOCR {
            session.selectionView.showHint("框选区域后按 Enter 自动识别文字", duration: 2.0)
            session.selectionView.onConfirmCopy = { [weak self, weak session] in
                guard let self, let session else { return }
                handleOCR(from: session)
            }
        }
        session.start()
    }

    private func handleSavePNG(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        // 保存面板默认层级低于 .screenSaver，弹出前临时隐藏遮罩，防止弹窗被遮挡假死。
        let previousLevel = session.overlayWindow.level
        session.overlayWindow.level = .normal
        session.overlayWindow.orderOut(nil)
        let result = imageSaveService.savePNG(cropped)
        guard activeSession === session, !session.isFinished else { return }
        switch result {
        case .saved:
            session.finish(reason: .savePNG)
        case .cancelled:
            restoreOverlay(session, level: previousLevel)
        case let .failed(message):
            session.selectionView.showHint(message)
            restoreOverlay(session, level: previousLevel)
        }
    }

    private func restoreOverlay(_ session: CaptureSession, level: NSWindow.Level) {
        session.overlayWindow.level = level
        session.overlayWindow.makeKeyAndOrderFront(nil)
        session.overlayWindow.makeFirstResponder(session.selectionView)
    }

    private func handleSessionFinish(_ session: CaptureSession, reason: CaptureSession.FinishReason) {
        guard activeSession === session else { return }
        ocrTask?.cancel()
        ocrTask = nil
        barcodeTask?.cancel()
        barcodeTask = nil
        let outcome = resolveFinishOutcome(session: session, reason: reason)
        activeDisplayID = nil
        pendingAutoOCR = false
        clearSessionCallbacks(session)
        activeSession = nil
        captureTask = nil
        restorePreviousAppFocus()
        deliverFinishOutcome(outcome)
    }

    private func clearSessionCallbacks(_ session: CaptureSession) {
        session.onFinish = nil
        session.onRequestSavePNG = nil
        session.onRequestOCR = nil
        session.onRequestBarcode = nil
        session.onRequestScrollCapture = nil
    }

    func recordLastRegionIfValid(session: CaptureSession, displayID: CGDirectDisplayID) {
        guard let local = session.selectionView.selectionRect, session.selectionView.hasValidSelection else { return }
        let rawGlobal = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: session.screenFrame)
        lastRegion = LastCaptureRegion(displayID: displayID, globalAppKitRect: rawGlobal)
    }

    func exportSelection(from session: CaptureSession, reason: CaptureSession.FinishReason) -> String? {
        guard let cropped = session.croppedImage(), let globalRect = session.selectionGlobalRect() else {
            return "无法生成选区图像，请重新框选后重试。"
        }
        switch reason {
        case .copy:
            let success = isCopyAsFileEnabled
                ? pasteboardService.writeImageAsFileURL(cropped)
                : pasteboardService.writeImage(cropped, pointSize: globalRect.size)
            if !success {
                return "写入剪贴板失败，请重试。"
            }
        case .pin:
            let hasBakedShadow = session.selectionView.activeExportStyle.shadowEnabled
            pinManager.addPin(image: cropped, frame: globalRect, hasBakedShadow: hasBakedShadow)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG, .scrollCapture:
            break
        }
        return nil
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

extension CaptureManager {
    func handleOCR(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard session.selectionView.hasValidSelection else {
            session.selectionView.showHint("请先选择截图区域")
            return
        }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        barcodeTask?.cancel()
        barcodeTask = nil
        barcodeRequestID &+= 1
        session.selectionView.showHint("正在识别文字…", duration: nil)
        ocrTask?.cancel()
        ocrRequestID &+= 1
        let requestID = ocrRequestID
        ocrTask = Task { [weak self, ocrService] in
            guard let self else { return }
            defer {
                if self.ocrRequestID == requestID {
                    self.ocrTask = nil
                }
            }
            do {
                let text = try await ocrService.recognizeText(in: cropped)
                handleOCRSuccess(text, requestID: requestID, session: session)
            } catch is CancellationError {
                return
            } catch {
                handleOCRError(error, requestID: requestID, session: session)
            }
        }
    }

    private func handleOCRSuccess(_ text: String, requestID: UInt64, session: CaptureSession) {
        guard isCurrentOCRRequest(requestID: requestID, session: session) else { return }
        if pasteboardService.writeString(text) {
            session.finish(reason: .ocrCopy)
            onStatusMessage?("已识别并复制文字")
        } else {
            session.selectionView.showHint("写入剪贴板失败")
        }
    }

    private func handleOCRError(_ error: Error, requestID: UInt64, session: CaptureSession) {
        guard isCurrentOCRRequest(requestID: requestID, session: session) else { return }
        if case OCRError.noTextFound = error {
            session.selectionView.showHint("未识别到文字，剪贴板未修改")
        } else {
            session.selectionView.showHint("文字识别失败，请重试")
        }
    }

    private func isCurrentOCRRequest(requestID: UInt64, session: CaptureSession) -> Bool {
        !Task.isCancelled && ocrRequestID == requestID && activeSession === session
    }
}
