import AppKit
import OSLog

struct CaptureScreenSnapshot: Sendable {
    let frame: CGRect
    let scale: CGFloat
    let displayID: CGDirectDisplayID
}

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
    let ocrCoordinator: OCRTaskCoordinator
    let barcodeService: BarcodeService
    let scrollCaptureCoordinator: ScrollCaptureCoordinator
    let imageSaveService: ImageSaveService
    let fileCopyService: ImageFileCopyService
    let exportPostProcessor: ExportPostProcessor
    let historyStore: CaptureHistoryStore
    let preferencesStore: CapturePreferencesStore?

    private(set) var activeSession: CaptureSession?
    var isCapturingTransition = false
    var hasActiveSession: Bool {
        activeSession != nil || scrollCaptureCoordinator.isActive
    }

    private(set) var lastRegion: LastCaptureRegion?
    private(set) var lastRegionGeneration: UInt64 = 0
    var activeDisplayID: CGDirectDisplayID?
    var pendingAutoOCR = false
    var captureTask: Task<Void, Never>?
    var savePNGTask: Task<Void, Never>?
    var savePNGRequestID: UInt64 = 0
    var quickSaveTask: Task<Void, Never>?
    var quickSaveRequestID: UInt64 = 0
    var savePNGHandler: (@MainActor (CGImage) async -> ImageSaveResult)?
    var quickSaveHandler: (@MainActor (CGImage) async -> QuickSaveResult)?
    /// Test seam overriding runtime HDR capture eligibility while keeping per-capture preference re-evaluation.
    var hdrRuntimeEligibilityOverride: Bool?
    var inlineCopyTask: Task<Void, Never>?
    var clipboardExportRequestID: UInt64 = 0
    var lastHDRDowngradeHintReason: DowngradeReason?
    var hdrInlineHEICEncoder: (@Sendable (CGImage) throws -> Data)?
    var fileCopySnapshotRenderer: (
        @Sendable (CaptureExportSourceSnapshot, ImageExportFormat) throws -> RenderedExportImage
    )?

    var temporaryPNGWriter: (@MainActor (CGImage) async -> URL?)? {
        get { fileCopyService.temporaryPNGWriter }
        set { fileCopyService.temporaryPNGWriter = newValue }
    }

    var fileCopyTasks: [UInt64: Task<Void, Never>] = [:]
    var fileCopyRequestID: UInt64 = 0
    var barcodeTask: Task<Void, Never>?
    var captureRequestID: UInt64 = 0
    var barcodeRequestID: UInt64 = 0
    var previousFrontmostApp: NSRunningApplication?

    var isOCRInProgress: Bool { ocrCoordinator.isRunning }

    var isMagnifierEnabled = true
    var isWindowSnappingEnabled = false
    var isCopyAsFileEnabled = false
    var ordersOverlayFront = true
    var screenSnapshotProvider: (() -> CaptureScreenSnapshot?)?

    /// Injected by the App layer to show permission guidance or capture failure notices when access is missing.
    var extraExcludedWindowNumbersProvider: (() -> [Int])?
    var onPermissionDenied: (() -> Void)?
    var onPermissionGuideRequested: (() -> Void)?
    var onCaptureError: ((String) -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onOCRProgressMessage: ((String) -> Void)?
    var onOCRProgressDismissed: (() -> Void)?
    var onBarcodeWebURLDetected: ((URL) -> Void)?
    var isRecordingActiveProvider: (() -> Bool)?
    var isRecordingSelectionActiveProvider: (() -> Bool)?
    var onRecordingActiveCaptureBlocked: (() -> Void)?

    init(
        permissionService: ScreenCapturePermissionProviding,
        screenCaptureService: ScreenCapturing,
        pasteboardService: PasteboardService,
        pinManager: PinManager,
        ocrService: OCRRecognizing = OCRService(),
        ocrCoordinator: OCRTaskCoordinator? = nil,
        barcodeService: BarcodeService = BarcodeService(),
        imageSaveService: ImageSaveService = ImageSaveService(),
        preferencesStore: CapturePreferencesStore? = nil,
        historyStore: CaptureHistoryStore = CaptureHistoryStore()
    ) {
        self.permissionService = permissionService
        self.screenCaptureService = screenCaptureService
        self.pasteboardService = pasteboardService
        self.pinManager = pinManager
        self.ocrCoordinator = ocrCoordinator ?? OCRTaskCoordinator(
            ocrService: ocrService,
            pasteboardService: pasteboardService
        )
        self.barcodeService = barcodeService
        self.imageSaveService = imageSaveService
        self.preferencesStore = preferencesStore
        self.historyStore = historyStore
        let copyService = ImageFileCopyService(pasteboardService: pasteboardService)
        fileCopyService = copyService
        exportPostProcessor = ExportPostProcessor(imageSaveService: imageSaveService)
        scrollCaptureCoordinator = ScrollCaptureCoordinator(
            screenCaptureService: screenCaptureService,
            pasteboardService: pasteboardService,
            pinManager: pinManager,
            imageSaveService: imageSaveService,
            fileCopyService: copyService
        )
        scrollCaptureCoordinator.onStatusMessage = { [weak self] message in
            self?.onStatusMessage?(message)
        }
        scrollCaptureCoordinator.onError = { [weak self] message in
            // The panel stays visible during a scroll session; present errors via a non-modal toast and panel state to
            // avoid NSAlert modality and window-level issues.
            self?.onStatusMessage?(message)
        }
        scrollCaptureCoordinator.onPermissionRevoked = { [weak self] in
            self?.onPermissionDenied?()
        }
        scrollCaptureCoordinator.isPermissionGrantedProvider = { [weak self] in
            self?.permissionService.isGranted ?? false
        }
        scrollCaptureCoordinator.onPermissionGuideRequested = { [weak self] in
            self?.onPermissionGuideRequested?()
        }
    }

    private func startCapture(autoOCR: Bool) {
        guard isRecordingActiveProvider?() != true else {
            notifyRecordingActiveCaptureBlocked()
            return
        }
        guard isRecordingSelectionActiveProvider?() != true else {
            onStatusMessage?(L10n.tr("record.hint.selectionActive"))
            return
        }
        // Default "ignore duplicate triggers": never stack sessions when one is active or an async capture is in
        // progress.
        guard !hasActiveSession, !isCapturingTransition else {
            logger.info("Ignored duplicate capture trigger")
            return
        }
        guard permissionService.isGranted else {
            onPermissionDenied?()
            return
        }

        guard let screenSnapshot = resolveCaptureScreen() else { return }
        let screenFrame = screenSnapshot.frame
        let pixelSize = CGSize(
            width: screenFrame.width * screenSnapshot.scale,
            height: screenFrame.height * screenSnapshot.scale
        )
        pendingAutoOCR = autoOCR
        activeDisplayID = screenSnapshot.displayID
        let candidates = resolveWindowSnappingCandidates(screenFrame: screenFrame)
        if screenSnapshotProvider == nil, NSScreen.screens.count > 1 {
            let allSnapshots = resolveAllScreenSnapshots()
            if allSnapshots.count > 1 {
                performMultiScreenCapture(
                    primarySnapshot: screenSnapshot,
                    snapshots: allSnapshots,
                    windowCandidates: candidates
                )
                return
            }
        }
        performCapture(
            displayID: screenSnapshot.displayID,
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
                let excludedNumbers = (extraExcludedWindowNumbersProvider?() ?? []).filter { $0 > 0 }
                let result = try await Self.captureSingleScreenPayload(
                    service: screenCaptureService,
                    captureHDR: isHDRCaptureEligible,
                    displayID: displayID,
                    pixelSize: pixelSize,
                    excludingWindowNumbers: excludedNumbers
                )
                try Task.checkCancellation()
                guard !Task.isCancelled, captureRequestID == requestID, activeSession == nil else { return }
                presentSession(
                    screenFrame: screenFrame,
                    image: result.image,
                    windowCandidates: windowCandidates,
                    capturedHDRFrames: result.hdrFrames,
                    hdrCaptureMode: result.mode
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, captureRequestID == requestID else { return }
                previousFrontmostApp = nil
                logger.error("Capture failed: \(error.localizedDescription, privacy: .public)")
                onCaptureError?(L10n.tr("capture.failed.permission"))
            }
        }
    }

    func configureAndStartSession(_ session: CaptureSession) {
        session.onFinish = { [weak self] finishedSession, reason in
            self?.handleSessionFinish(finishedSession, reason: reason)
        }
        session.onRequestSavePNG = { [weak self] currentSession in
            self?.handleSavePNG(from: currentSession)
        }
        session.onRequestQuickSave = { [weak self] currentSession in
            self?.handleQuickSave(from: currentSession)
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
        lastHDRDowngradeHintReason = nil
        session.selectionView.onHDRQualificationMayHaveChanged = { [weak self] in
            self?.lastHDRDowngradeHintReason = nil
        }
        if pendingAutoOCR {
            session.selectionView.showHint(L10n.tr("capture.autoOCR.hint"), duration: 2.0)
            session.selectionView.onConfirmCopy = { [weak self, weak session] in
                guard let self, let session else { return }
                handleOCR(from: session)
            }
        }
        session.start(ordersFront: ordersOverlayFront)
    }

    private func handleSessionFinish(_ session: CaptureSession, reason: CaptureSession.FinishReason) {
        guard activeSession === session else { return }
        barcodeTask?.cancel()
        barcodeTask = nil
        if reason != .savePNG {
            savePNGTask?.cancel()
            savePNGTask = nil
            quickSaveRequestID &+= 1
            quickSaveTask?.cancel()
            quickSaveTask = nil
        } else {
            quickSaveTask = nil
        }
        let outcome = resolveFinishOutcome(session: session, reason: reason)
        activeDisplayID = nil
        pendingAutoOCR = false
        clearSessionCallbacks(session)
        activeSession = nil
        captureTask = nil
        restorePreviousAppFocus()
        deliverFinishOutcome(outcome)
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
    func makeLastRegionIfValid(session: CaptureSession, displayID: CGDirectDisplayID) -> LastCaptureRegion? {
        guard !session.selectionView.isReplayingHistory,
              let local = session.selectionView.selectionRect,
              session.selectionView.hasValidSelection
        else { return nil }
        let rawGlobal = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: session.screenFrame)
        if let layout = session.multiScreenLayout {
            guard let tile = layout.singleContainingTile(forGlobalRect: rawGlobal) else { return nil }
            return LastCaptureRegion(displayID: tile.displayID, globalAppKitRect: rawGlobal)
        }
        return LastCaptureRegion(displayID: displayID, globalAppKitRect: rawGlobal)
    }

    func recordLastRegionIfValid(session: CaptureSession, displayID: CGDirectDisplayID) {
        guard let region = makeLastRegionIfValid(session: session, displayID: displayID) else { return }
        lastRegionGeneration &+= 1
        lastRegion = region
    }

    func updateLastRegion(_ region: LastCaptureRegion, expectedGeneration: UInt64) {
        guard lastRegionGeneration == expectedGeneration else { return }
        lastRegionGeneration &+= 1
        lastRegion = region
    }
}

extension CaptureManager {
    func notifyRecordingActiveCaptureBlocked() {
        onStatusMessage?(L10n.tr("record.hint.alreadyRecording"))
        onRecordingActiveCaptureBlocked?()
    }

    func startCapture() {
        startCapture(autoOCR: false)
    }

    func startCaptureForOCR() {
        startCapture(autoOCR: true)
    }
}

extension CaptureManager {
    private func resolveWindowSnappingCandidates(screenFrame: CGRect) -> [CGRect] {
        guard isWindowSnappingEnabled else { return [] }
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY
        return WindowSnappingService.currentScreenCandidates(
            screenFrame: screenFrame,
            primaryMaxY: primaryMaxY
        )
    }

    private func resolveCaptureScreen() -> CaptureScreenSnapshot? {
        if let injected = screenSnapshotProvider {
            guard let snapshot = injected() else {
                onCaptureError?(L10n.tr("capture.error.noScreen"))
                return nil
            }
            return snapshot
        }
        guard let screen = ScreenLocator.screenAtMouse() else {
            onCaptureError?(L10n.tr("capture.error.noScreen"))
            return nil
        }
        guard let displayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else {
            onCaptureError?(L10n.tr("capture.error.unknownDisplay"))
            return nil
        }
        return CaptureScreenSnapshot(
            frame: screen.frame,
            scale: screen.backingScaleFactor,
            displayID: displayNumber.uint32Value
        )
    }
}
