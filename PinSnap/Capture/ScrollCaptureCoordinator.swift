import AppKit
import CoreGraphics
import OSLog

/// 滚动长截图启动参数（从静态选区会话无缝移交）。
struct ScrollCaptureRequest: Sendable {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let screenScale: CGFloat
    let localSelectionRect: CGRect
    let globalSelectionRect: CGRect
    let initialCroppedImage: CGImage
    let exportStyle: ExportStyle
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

    init(limits: ScrollStitchLimits) {
        stitcher = ScrollStitcher(limits: limits)
    }

    func start(with initialImage: CGImage) -> Snapshot {
        let status = stitcher.appendFrame(initialImage)
        return makeSnapshot(status: status, includeThumbnail: true)
    }

    func appendFullFrame(
        _ fullImage: CGImage,
        localSelectionRect: CGRect,
        screenSize: CGSize
    ) -> Snapshot? {
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localSelectionRect,
            screenSize: screenSize,
            imagePixelSize: CGSize(width: fullImage.width, height: fullImage.height)
        )
        guard let cropped = RenderEngine.renderCrop(image: fullImage, pixelRect: pixelRect) else {
            return nil
        }
        let status = stitcher.appendFrame(cropped)
        let shouldRenderThumb = switch status {
        case .initialized, .appended, .limitReached:
            true
        case .unchanged, .scrolledUp, .noOverlap, .widthMismatch, .invalidFrame:
            false
        }
        return makeSnapshot(status: status, includeThumbnail: shouldRenderThumb)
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

/// 负责滚动长截图会话生命周期：短时帧采样、后台垂直拼接、实时预览与统一导出。
/// 退出或完成后立即停止采集任务并释放全部帧缓冲。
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
    let limits: ScrollStitchLimits
    let pollInterval: Duration

    private(set) var isActive = false
    var isPaused = false
    var isLimitReached = false
    var isScreenConfigInvalid = false
    var lastStitchedWidth = 0
    var lastStitchedHeight = 0
    var activeRequest: ScrollCaptureRequest?
    var worker: ScrollStitchingWorker?
    var samplingTask: Task<Void, Never>?
    var exportTask: Task<Void, Never>?
    var borderWindow: ScrollCaptureBorderWindow?
    var previewPanel: ScrollPreviewPanel?
    var sessionGeneration: UInt64 = 0
    var isCopyAsFileEnabled = false
    var isExporting = false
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
        limits: ScrollStitchLimits = .default,
        pollInterval: Duration = .milliseconds(120)
    ) {
        self.screenCaptureService = screenCaptureService
        self.pasteboardService = pasteboardService
        self.pinManager = pinManager
        self.imageSaveService = imageSaveService
        self.limits = limits
        self.pollInterval = pollInterval
    }

    func start(request: ScrollCaptureRequest, copyAsFileEnabled: Bool) {
        guard !isActive else {
            logger.info("已有进行中的长截图会话，忽略重复启动")
            return
        }
        sessionGeneration &+= 1
        let generation = sessionGeneration
        isActive = true
        isPaused = false
        isLimitReached = false
        isScreenConfigInvalid = false
        isExporting = false
        lastStitchedWidth = request.initialCroppedImage.width
        lastStitchedHeight = request.initialCroppedImage.height
        activeRequest = request
        isCopyAsFileEnabled = copyAsFileEnabled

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
        installScreenObserver()

        let stitchWorker = ScrollStitchingWorker(limits: limits)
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

    func resumeSampling() {
        guard isActive, isPaused, !isLimitReached, !isScreenConfigInvalid, !isExporting,
              let request = activeRequest, let stitchWorker = worker
        else { return }
        isPaused = false
        previewPanel?.setResumeVisible(false)
        borderWindow?.setStatusColor(.controlAccentColor)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: "已恢复采样，请继续向下滚动"
        )
        let generation = sessionGeneration
        stopSamplingTask()
        samplingTask = Task { [weak self] in
            guard let self else { return }
            await runSamplingLoop(request: request, worker: stitchWorker, generation: generation)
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

    func isCurrentSession(_ generation: UInt64) -> Bool {
        isActive && sessionGeneration == generation
    }

    func stopSamplingTask() {
        samplingTask?.cancel()
        samplingTask = nil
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
        isActive = false
        isPaused = true
        isExporting = false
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
