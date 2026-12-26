import AppKit
import CoreGraphics
import OSLog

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

    let processingQueue = DispatchQueue(label: "io.github.solarisbytes.PinSnap.scroll.pipeline")

    var phase: ScrollCapturePhase = .idle
    var interruptionReason: ScrollInterruptionReason?
    var hasCommittedFrame = false
    var isLimitReached = false
    var isScreenConfigInvalid = false
    var hasGapWarning = false
    var hasBudgetWarning = false
    var isExporting = false, isCopyAsFileEnabled = false, showsCaptureUI = true
    var lastStitchedWidth = 0, lastStitchedHeight = 0
    var consecutiveNoOverlapCount = 0
    var activeRequest: ScrollCaptureRequest?
    var pipelineBox: ScrollPipelineBox?
    var borderWindow: ScrollCaptureBorderWindow?, previewPanel: ScrollPreviewPanel?
    var sessionGeneration: UInt64 = 0
    var savePNGHandler: (@MainActor (CGImage) async -> ImageSaveResult)?

    var activeSource: (any ScrollFrameSource)?
    var activeSourceToken: ScrollSourceToken?
    var updateContinuation: AsyncStream<ScrollSessionUpdate>.Continuation?
    var samplingTask: Task<Void, Never>?
    var startSourceTask: Task<Void, Never>?
    var exportTask: Task<Void, Never>?
    var doneTask: Task<Void, Never>?
    var exclusionUpdateTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    var primaryFrameSourceFactory: ((ScrollStreamSpec, [Int]) -> any ScrollFrameSource)?
    var fallbackFrameSourceFactory: ((ScrollStreamSpec, [Int]) -> any ScrollFrameSource)?
    var extraExcludedWindowNumbersProvider: (() -> [Int])?
    var onStatusMessage: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onDidEnd: (() -> Void)?
    var onPermissionRevoked: (() -> Void)?
    var isPermissionGrantedProvider: (() -> Bool)?
    var onPermissionGuideRequested: (() -> Void)?

    var isActive: Bool { phase != .idle }

    var isPaused: Bool {
        switch phase {
        case .finished, .interrupted, .idle: true
        case .starting, .ready, .capturing: false
        }
    }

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
        prepareSessionState(for: request, copyAsFileEnabled: copyAsFileEnabled)
        presentStartingUI(for: request)
        installScreenObserver()
        let generation = sessionGeneration
        startSourceTask = Task { [weak self] in
            guard let self else { return }
            await launchSource(allowFallback: true, generation: generation)
        }
    }

    func currentExcludedWindowNumbers() -> [Int] {
        var numbers: [Int] = []
        if let borderNum = borderWindow?.windowNumber, borderNum > 0 { numbers.append(borderNum) }
        if let panelNum = previewPanel?.windowNumber, panelNum > 0 { numbers.append(panelNum) }
        if let extra = extraExcludedWindowNumbersProvider?() {
            numbers.append(contentsOf: extra.filter { $0 > 0 })
        }
        return Array(Set(numbers))
    }

    func isCurrentSession(_ generation: UInt64) -> Bool {
        isActive && sessionGeneration == generation
    }

    func syncOnPipeline<T>(_ work: (ScrollPipelineBox) -> T) -> T? {
        guard let pipelineBox else { return nil }
        return processingQueue.sync { work(pipelineBox) }
    }

    func asyncOnPipeline<T: Sendable>(_ work: @escaping @Sendable (ScrollPipelineBox) -> T) async -> T? {
        guard let box = pipelineBox else { return nil }
        return await withCheckedContinuation { continuation in
            processingQueue.async {
                continuation.resume(returning: work(box))
            }
        }
    }

    func placeholderThumbnail(from image: CGImage?) -> CGImage? {
        guard let image else { return nil }
        let thumbWidth = 220
        let scale = min(1, CGFloat(thumbWidth) / CGFloat(max(image.width, 1)))
        let thumbHeight = max(1, min(210, Int((CGFloat(image.height) * scale).rounded())))
        guard let context = CGContext(
            data: nil,
            width: thumbWidth,
            height: thumbHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: thumbWidth, height: thumbHeight))
        return context.makeImage()
    }

    func installScreenObserver() {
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

    func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }
}
