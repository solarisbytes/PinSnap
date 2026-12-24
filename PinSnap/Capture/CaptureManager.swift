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
    private let ocrService: OCRService
    private let barcodeService: BarcodeService
    private let imageSaveService: ImageSaveService

    private(set) var activeSession: CaptureSession?
    private(set) var isCapturingTransition = false
    private var captureTask: Task<Void, Never>?
    private var ocrTask: Task<Void, Never>?
    private var barcodeTask: Task<Void, Never>?
    private var captureRequestID: UInt64 = 0
    private var ocrRequestID: UInt64 = 0
    private var barcodeRequestID: UInt64 = 0
    private var previousFrontmostApp: NSRunningApplication?

    var isMagnifierEnabled = true
    var isWindowSnappingEnabled = false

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
        activeSession = session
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

    private func handleOCR(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        // 与条码识别任务互斥，避免并发后台 Vision 请求浪费算力。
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

    private func handleSessionFinish(_ session: CaptureSession, reason: CaptureSession.FinishReason) {
        guard activeSession === session else { return }
        ocrTask?.cancel()
        ocrTask = nil
        barcodeTask?.cancel()
        barcodeTask = nil
        // 先完成裁剪与导出，再释放会话，确保 Pin/剪贴板不持有整屏原图。
        // 错误/状态回调延后到会话状态清理完成后执行，避免模态弹窗期间 activeSession 残留。
        var deferredError: String?
        var deferredStatus: String?
        switch reason {
        case .cancel, .savePNG, .ocrCopy, .barcodeCopy:
            break
        case let .colorPick(hex):
            if !pasteboardService.writeString(hex) {
                deferredError = "复制色值失败，请重试。"
            } else {
                deferredStatus = "已复制色值 \(hex)"
            }
        case .copy, .pin:
            deferredError = exportSelection(from: session, reason: reason)
        }
        session.onFinish = nil
        session.onRequestSavePNG = nil
        session.onRequestOCR = nil
        session.onRequestBarcode = nil
        activeSession = nil
        captureTask = nil
        restorePreviousAppFocus()
        if let deferredError {
            onCaptureError?(deferredError)
        } else if let deferredStatus {
            onStatusMessage?(deferredStatus)
        }
    }

    private func exportSelection(from session: CaptureSession, reason: CaptureSession.FinishReason) -> String? {
        guard let cropped = session.croppedImage(), let globalRect = session.selectionGlobalRect() else {
            return "无法生成选区图像，请重新框选后重试。"
        }
        switch reason {
        case .copy:
            if !pasteboardService.writeImage(cropped, pointSize: globalRect.size) {
                return "写入剪贴板失败，请重试。"
            }
        case .pin:
            let hasBakedShadow = session.selectionView.activeExportStyle.shadowEnabled
            pinManager.addPin(image: cropped, frame: globalRect, hasBakedShadow: hasBakedShadow)
        case .cancel, .colorPick, .ocrCopy, .barcodeCopy, .savePNG:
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
    func handleBarcode(from session: CaptureSession) {
        guard activeSession === session else { return }
        guard let cropped = session.croppedImage() else {
            session.selectionView.showHint("无法生成选区图像")
            return
        }
        // 与 OCR 识别任务互斥，避免并发后台 Vision 请求浪费算力。
        ocrTask?.cancel()
        ocrTask = nil
        ocrRequestID &+= 1
        session.selectionView.showHint("正在识别二维码 / 条形码…", duration: nil)
        barcodeTask?.cancel()
        barcodeRequestID &+= 1
        let requestID = barcodeRequestID
        barcodeTask = Task { [weak self, barcodeService] in
            guard let self else { return }
            defer {
                if self.barcodeRequestID == requestID {
                    self.barcodeTask = nil
                }
            }
            do {
                let payloads = try await barcodeService.detectBarcodes(in: cropped)
                handleBarcodeSuccess(payloads, requestID: requestID, session: session)
            } catch is CancellationError {
                return
            } catch {
                handleBarcodeError(error, requestID: requestID, session: session)
            }
        }
    }

    private func handleBarcodeSuccess(_ payloads: [String], requestID: UInt64, session: CaptureSession) {
        guard !Task.isCancelled, barcodeRequestID == requestID, activeSession === session else { return }
        let merged = BarcodeService.formatClipboardText(from: payloads)
        if pasteboardService.writeString(merged) {
            let webURL = BarcodeService.webURL(from: payloads)
            session.finish(reason: .barcodeCopy)
            if payloads.count > 1 {
                onStatusMessage?("已识别 \(payloads.count) 个条码并复制")
            } else {
                onStatusMessage?("已识别并复制条码内容")
            }
            if let webURL {
                onBarcodeWebURLDetected?(webURL)
            }
        } else {
            session.selectionView.showHint("写入剪贴板失败")
        }
    }

    private func handleBarcodeError(_ error: Error, requestID: UInt64, session: CaptureSession) {
        guard !Task.isCancelled, barcodeRequestID == requestID, activeSession === session else { return }
        if case BarcodeError.noBarcodeFound = error {
            session.selectionView.showHint("未识别到二维码 / 条形码，剪贴板未修改")
        } else {
            session.selectionView.showHint("条码识别失败，请重试")
        }
    }
}
