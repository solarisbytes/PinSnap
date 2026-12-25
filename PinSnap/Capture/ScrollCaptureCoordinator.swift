import AppKit
import CoreGraphics
import OSLog

/// Scroll capture launch parameters (handed off seamlessly from the static selection session).
struct ScrollCaptureRequest: Sendable {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let screenScale: CGFloat
    let screenPixelSize: CGSize
    let localSelectionRect: CGRect
    let globalSelectionRect: CGRect
    let initialCroppedImage: CGImage
    let exportStyle: ExportStyle

    init(
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        screenScale: CGFloat,
        screenPixelSize: CGSize? = nil,
        localSelectionRect: CGRect,
        globalSelectionRect: CGRect,
        initialCroppedImage: CGImage,
        exportStyle: ExportStyle
    ) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.screenScale = screenScale
        self.screenPixelSize = screenPixelSize ?? CGSize(
            width: screenFrame.width * screenScale,
            height: screenFrame.height * screenScale
        )
        self.localSelectionRect = localSelectionRect
        self.globalSelectionRect = globalSelectionRect
        self.initialCroppedImage = initialCroppedImage
        self.exportStyle = exportStyle
    }
}

actor ScrollStitchingWorker {
    struct Snapshot: Sendable {
        let status: ScrollStitchStatus
        let width: Int
        let height: Int
        let frameCount: Int
        let isLimitReached: Bool
        let thumbnail: CGImage?
    }

    struct ExportBundle: Sendable {
        let image: CGImage
        let stitchedWidth: Int
        let stitchedHeight: Int
        let didApplyStyle: Bool
    }

    private var stitcher: ScrollStitcher
    private var initialStatus: ScrollStitchStatus?

    init(limits: ScrollStitchLimits, initialImage: CGImage? = nil) {
        var stitcher = ScrollStitcher(limits: limits)
        if let initialImage {
            initialStatus = stitcher.appendFrame(initialImage)
        }
        self.stitcher = stitcher
    }

    func start(with initialImage: CGImage) -> Snapshot {
        let status: ScrollStitchStatus
        if let preloaded = initialStatus {
            status = preloaded
            initialStatus = nil
        } else {
            status = stitcher.appendFrame(initialImage)
        }
        return makeSnapshot(status: status, includeThumbnail: true)
    }

    func appendRegionImage(_ regionImage: CGImage) -> Snapshot {
        let status = stitcher.appendFrame(regionImage)
        let shouldRenderThumb = switch status {
        case .initialized, .appended, .limitReached:
            true
        case .unchanged, .scrolledUp, .noOverlap, .widthMismatch, .invalidFrame:
            false
        }
        return makeSnapshot(status: status, includeThumbnail: shouldRenderThumb)
    }

    func rebaseReference(with image: CGImage) -> Bool {
        stitcher.rebaseReference(to: image)
    }

    func renderExportBundle(style: ExportStyle, scale: CGFloat) -> ExportBundle? {
        PerformanceSignpost.measure("ScrollRenderFinal") {
            guard let stitched = stitcher.renderStitchedImage() else { return nil }
            let styled = style.isDefault ? nil : RenderEngine.applyExportStyle(to: stitched, style: style, scale: scale)
            return ExportBundle(
                image: styled ?? stitched,
                stitchedWidth: stitched.width,
                stitchedHeight: stitched.height,
                didApplyStyle: styled != nil
            )
        }
    }

    func reset() {
        stitcher.reset()
    }

    private func makeSnapshot(status: ScrollStitchStatus, includeThumbnail: Bool) -> Snapshot {
        Snapshot(
            status: status,
            width: stitcher.imageWidth,
            height: stitcher.totalHeight,
            frameCount: stitcher.frameCount,
            isLimitReached: stitcher.isLimitReached,
            thumbnail: includeThumbnail ? stitcher.renderThumbnail() : nil
        )
    }
}

/// Owns the scroll capture session lifecycle: short-interval frame sampling, background vertical stitching, live
/// preview, and unified export.
/// Immediately stops capture tasks and releases all frame buffers on exit or completion.
@MainActor
final class ScrollCaptureCoordinator {
    let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
        category: "ScrollCapture"
    )
    let screenCaptureService: ScreenCapturing
    let pasteboardService: PasteboardService
    let pinManager: PinManager
    let imageSaveService: ImageSaveService
    let fileCopyService: ImageFileCopyService
    let exportPostProcessor: ExportPostProcessor
    let limits: ScrollStitchLimits
    let pollInterval: Duration
    let maxConsecutiveNoOverlapFrames: Int

    private(set) var isActive = false
    var isPaused = false, isLimitReached = false, isScreenConfigInvalid = false
    var lastStitchedWidth = 0, lastStitchedHeight = 0
    var consecutiveNoOverlapCount = 0, consecutiveUnchangedCount = 0
    var isTransientNoOverlapWarning = false
    var activeRequest: ScrollCaptureRequest?
    var worker: ScrollStitchingWorker?
    var samplingTask: Task<Void, Never>?, exportTask: Task<Void, Never>?
    var borderWindow: ScrollCaptureBorderWindow?, previewPanel: ScrollPreviewPanel?
    var sessionGeneration: UInt64 = 0
    var isCopyAsFileEnabled = false, isExporting = false, needsBaselineReset = false, showsCaptureUI = true
    var savePNGHandler: (@MainActor (CGImage) async -> ImageSaveResult)?

    private var screenObserver: NSObjectProtocol?

    var extraExcludedWindowNumbersProvider: (() -> [Int])?
    var onStatusMessage: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onDidEnd: (() -> Void)?

    init(
        screenCaptureService: ScreenCapturing,
        pasteboardService: PasteboardService,
        pinManager: PinManager,
        imageSaveService: ImageSaveService = ImageSaveService(),
        fileCopyService: ImageFileCopyService? = nil,
        limits: ScrollStitchLimits = .default,
        pollInterval: Duration = .milliseconds(65),
        maxConsecutiveNoOverlapFrames: Int = 3
    ) {
        self.screenCaptureService = screenCaptureService
        self.pasteboardService = pasteboardService
        self.pinManager = pinManager
        self.imageSaveService = imageSaveService
        self.fileCopyService = fileCopyService ?? ImageFileCopyService(pasteboardService: pasteboardService)
        exportPostProcessor = ExportPostProcessor(imageSaveService: imageSaveService)
        self.limits = limits
        self.pollInterval = pollInterval
        self.maxConsecutiveNoOverlapFrames = max(1, maxConsecutiveNoOverlapFrames)
    }

    func start(request: ScrollCaptureRequest, copyAsFileEnabled: Bool) {
        guard !isActive else {
            logger.info("Scrolling capture already active; ignored duplicate start")
            return
        }
        sessionGeneration &+= 1
        let generation = sessionGeneration
        isActive = true
        isPaused = false
        isLimitReached = false
        isScreenConfigInvalid = false
        isExporting = false
        needsBaselineReset = false
        consecutiveNoOverlapCount = 0
        consecutiveUnchangedCount = 0
        isTransientNoOverlapWarning = false
        lastStitchedWidth = request.initialCroppedImage.width
        lastStitchedHeight = request.initialCroppedImage.height
        activeRequest = request
        isCopyAsFileEnabled = copyAsFileEnabled

        if showsCaptureUI {
            let border = ScrollCaptureBorderWindow(regionGlobalRect: request.globalSelectionRect)
            let panel = ScrollPreviewPanel(
                anchorRect: request.globalSelectionRect,
                screenVisibleFrame: request.visibleFrame
            )
            bindPanelActions(panel)
            borderWindow = border
            previewPanel = panel
            border.orderFrontRegardless()
            panel.orderFrontRegardless()
        }
        installScreenObserver()

        let stitchWorker = ScrollStitchingWorker(limits: limits, initialImage: request.initialCroppedImage)
        worker = stitchWorker

        samplingTask = Task { [weak self] in
            guard let self else { return }
            let initial = await stitchWorker.start(with: request.initialCroppedImage)
            guard !Task.isCancelled, isCurrentSession(generation) else { return }
            applySnapshot(initial)
            if initial.isLimitReached {
                isPaused = true
                isLimitReached = true
                return
            }
            await runSamplingLoop(request: request, worker: stitchWorker, generation: generation)
        }
    }

    func resumeSampling(statusMessage: String? = nil, statusIsWarning: Bool = false) {
        guard isActive, isPaused, !isLimitReached, !isScreenConfigInvalid, !isExporting,
              let request = activeRequest, let stitchWorker = worker
        else { return }
        let shouldRebase = needsBaselineReset
        let isWarning = statusIsWarning || shouldRebase
        isPaused = false
        consecutiveNoOverlapCount = 0
        consecutiveUnchangedCount = 0
        isTransientNoOverlapWarning = false
        previewPanel?.setResumeVisible(false)
        previewPanel?.setExportEnabled(true)
        borderWindow?.setStatusColor(isWarning ? .systemOrange : .controlAccentColor)
        let statusText = if shouldRebase {
            L10n.tr("scroll.status.rebasing")
        } else {
            L10n.tr("scroll.status.resumed")
        }
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: statusMessage ?? statusText,
            isWarning: isWarning
        )
        let generation = sessionGeneration
        stopSamplingTask()
        samplingTask = Task { [weak self] in
            guard let self else { return }
            if shouldRebase {
                guard await rebaseBaseline(request: request, worker: stitchWorker, generation: generation)
                else { return }
            }
            await runSamplingLoop(request: request, worker: stitchWorker, generation: generation)
        }
    }

    private func rebaseBaseline(
        request: ScrollCaptureRequest,
        worker: ScrollStitchingWorker,
        generation: UInt64
    ) async -> Bool {
        let pixelSize = request.screenPixelSize
        do {
            let baseline = try await screenCaptureService.captureRegion(
                displayID: request.displayID,
                localSelectionRect: request.localSelectionRect,
                screenSize: request.screenFrame.size,
                screenPixelSize: pixelSize,
                excludingWindowNumbers: currentExcludedWindowNumbers()
            )
            guard !Task.isCancelled, isCurrentSession(generation) else { return false }
            guard await worker.rebaseReference(with: baseline) else {
                handleBaselineResetFailure(generation: generation)
                return false
            }
            needsBaselineReset = false
            onStatusMessage?(L10n.tr("scroll.status.rebased"))
            return true
        } catch is CancellationError {
            return false
        } catch {
            handleBaselineResetFailure(generation: generation)
            return false
        }
    }

    func currentExcludedWindowNumbers() -> [Int] {
        var numbers: [Int] = []
        if let borderNum = borderWindow?.windowNumber, borderNum > 0 { numbers.append(borderNum) }
        if let panelNum = previewPanel?.windowNumber, panelNum > 0 { numbers.append(panelNum) }
        if let extra = extraExcludedWindowNumbersProvider?() {
            numbers.append(contentsOf: extra.filter { $0 > 0 })
        }
        return numbers
    }

    func cancel() {
        finishSession(notify: true)
    }

    private func handleBaselineResetFailure(generation: UInt64) {
        guard isCurrentSession(generation) else { return }
        isPaused = true
        needsBaselineReset = true
        stopSamplingTask()
        borderWindow?.setStatusColor(.systemOrange)
        previewPanel?.setResumeVisible(true)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.error.baselineFailed"),
            isWarning: true
        )
    }

    private func installScreenObserver() {
        removeScreenObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenParametersChanged()
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    func finishSession(notify: Bool) {
        guard isActive else { return }
        isActive = false; isPaused = true; isExporting = false; needsBaselineReset = false
        consecutiveNoOverlapCount = 0; consecutiveUnchangedCount = 0; isTransientNoOverlapWarning = false
        sessionGeneration &+= 1
        removeScreenObserver()
        stopSamplingTask()
        exportTask?.cancel()
        exportTask = nil

        let workerToReset = worker
        worker = nil
        if let workerToReset {
            Task { await workerToReset.reset() }
        }

        if let panel = previewPanel {
            panel.onCopy = nil
            panel.onPin = nil
            panel.onSavePNG = nil
            panel.onResume = nil
            panel.onCancel = nil
            panel.orderOut(nil)
            panel.close()
        }
        previewPanel = nil

        if let border = borderWindow {
            border.orderOut(nil)
            border.close()
        }
        borderWindow = nil
        activeRequest = nil

        if notify {
            onDidEnd?()
        }
    }
}
