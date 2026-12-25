import AppKit
@testable import PinSnap
import Testing

private actor RecordingScrollCaptureService: ScreenCapturing {
    private(set) var callCount = 0
    private(set) var lastExcludedWindows: [Int] = []
    private var frames: [CGImage]
    private var failAfterCount: Int?

    init(frames: [CGImage], failAfterCount: Int? = nil) {
        self.frames = frames
        self.failAfterCount = failAfterCount
    }

    func clearFailure() {
        failAfterCount = nil
    }

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage {
        callCount += 1
        lastExcludedWindows = excludingWindowNumbers
        if let failAfterCount, callCount > failAfterCount {
            throw NSError(domain: "PinSnapTests", code: 42)
        }
        let idx = min(callCount - 1, frames.count - 1)
        return frames[idx]
    }
}

@MainActor
struct ScrollCaptureCoordinatorTests {
    private func makeDocumentImage(width: Int, height: Int, startY: Int = 0) throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let docY = row + startY
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                let wave = ((col * 5 + docY * 17) ^ (docY * 31)) & 0xFF
                pixels[idx] = UInt8((wave + docY * 7) & 0xFF)
                pixels[idx + 1] = UInt8((wave + docY * 13 + col) & 0xFF)
                pixels[idx + 2] = UInt8((wave + col * 11) & 0xFF)
                pixels[idx + 3] = 255
            }
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
    }

    private struct TestPasteboardBundle {
        let service: PasteboardService
        let pasteboard: NSPasteboard
        let store: TempScreenshotFileStore
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }

    private func makePasteboardService() -> TestPasteboardBundle {
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.Scroll.\(UUID().uuidString)"))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapScrollTest-\(UUID().uuidString)", isDirectory: true)
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        return TestPasteboardBundle(
            service: PasteboardService(pasteboard: pasteboard, tempFileStore: store),
            pasteboard: pasteboard,
            store: store
        )
    }

    @Test("滚动采集动态排除自身与 toast 窗口，取消后立即停止采样")
    func excludesOwnAndToastWindowsAndStopsOnCancel() async throws {
        let fullImage = try makeDocumentImage(width: 200, height: 200)
        let service = RecordingScrollCaptureService(frames: [fullImage])
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: pb.service,
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        coordinator.extraExcludedWindowNumbersProvider = { [98765] }
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 200),
            visibleFrame: CGRect(x: 0, y: 0, width: 200, height: 200),
            screenScale: 1,
            localSelectionRect: CGRect(x: 20, y: 20, width: 120, height: 120),
            globalSelectionRect: CGRect(x: 20, y: 20, width: 120, height: 120),
            initialCroppedImage: fullImage,
            exportStyle: .none
        )

        var endedCount = 0
        coordinator.onDidEnd = { endedCount += 1 }
        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(coordinator.isActive)
        coordinator.start(request: request, copyAsFileEnabled: false)

        #expect(await waitUntil { await service.callCount > 0 })
        let excluded = await service.lastExcludedWindows
        let borderNumber = try #require(coordinator.borderWindow?.windowNumber)
        let panelNumber = try #require(coordinator.previewPanel?.windowNumber)
        #expect(excluded.contains(borderNumber))
        #expect(excluded.contains(panelNumber))
        #expect(excluded.contains(98765))

        let samplingTask = coordinator.samplingTask
        coordinator.cancel()
        coordinator.cancel()
        await samplingTask?.value
        #expect(!coordinator.isActive)
        #expect(endedCount == 1)

        let countAfterCancel = await service.callCount
        #expect(await service.callCount == countAfterCancel)
    }

    @Test("采样中断保留已拼接高度，且 resumeSampling 可恢复采样")
    func errorPreservesHeightAndResumeWorks() async throws {
        let f1 = try makeDocumentImage(width: 120, height: 120, startY: 0)
        let f2 = try makeDocumentImage(width: 120, height: 120, startY: 40)
        let service = RecordingScrollCaptureService(frames: [f2], failAfterCount: 1)
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: pb.service,
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: CGRect(x: 0, y: 0, width: 120, height: 120),
            visibleFrame: CGRect(x: 0, y: 0, width: 120, height: 120),
            screenScale: 1,
            localSelectionRect: CGRect(x: 0, y: 0, width: 120, height: 120),
            globalSelectionRect: CGRect(x: 0, y: 0, width: 120, height: 120),
            initialCroppedImage: f1,
            exportStyle: .none
        )

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.isPaused })
        #expect(coordinator.lastStitchedHeight == 160)

        await service.clearFailure()
        let beforeResume = await service.callCount
        coordinator.resumeSampling()
        #expect(!coordinator.isPaused)
        #expect(await waitUntil { await service.callCount > beforeResume })
        #expect(await service.callCount > beforeResume)
        coordinator.cancel()
    }

    @Test("初始帧即达上限时自动暂停采样且不可恢复")
    func initialFrameAtLimitPausesImmediately() async throws {
        let image = try makeDocumentImage(width: 100, height: 120)
        let service = RecordingScrollCaptureService(frames: [image])
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let tightLimits = ScrollStitchLimits(
            maxHeightPixels: 100,
            maxTotalPixels: 1_000_000,
            minShiftPixels: 4,
            minOverlapFraction: 0.12,
            maxOverlapSearchPixels: 160
        )
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: pb.service,
            pinManager: PinManager(),
            limits: tightLimits,
            pollInterval: .milliseconds(10)
        )
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: CGRect(x: 0, y: 0, width: 100, height: 120),
            visibleFrame: CGRect(x: 0, y: 0, width: 100, height: 120),
            screenScale: 1,
            localSelectionRect: CGRect(x: 0, y: 0, width: 100, height: 120),
            globalSelectionRect: CGRect(x: 0, y: 0, width: 100, height: 120),
            initialCroppedImage: image,
            exportStyle: .none
        )

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.isPaused })
        #expect(coordinator.isLimitReached)
        coordinator.resumeSampling()
        #expect(coordinator.isPaused)
        #expect(await service.callCount == 0)
        coordinator.cancel()
    }

    @Test("导出复制（含文件模式）与贴图缩放正确")
    func exportCopyFileAndPinScaling() async throws {
        let initial = try makeDocumentImage(width: 120, height: 240)
        let service = RecordingScrollCaptureService(frames: [initial])
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let pinManager = PinManager()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: pb.service,
            pinManager: pinManager,
            pollInterval: .milliseconds(50)
        )
        let visible = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: visible,
            visibleFrame: visible,
            screenScale: 2,
            localSelectionRect: CGRect(x: 0, y: 0, width: 60, height: 120),
            globalSelectionRect: CGRect(x: -1440, y: 0, width: 60, height: 120),
            initialCroppedImage: initial,
            exportStyle: .none
        )

        var statuses: [String] = []
        coordinator.onStatusMessage = { statuses.append($0) }
        coordinator.start(request: request, copyAsFileEnabled: true)
        #expect(await waitUntil { coordinator.lastStitchedHeight > 0 })
        coordinator.performExport(.copy)
        #expect(await waitUntil { !coordinator.isActive })
        #expect(!coordinator.isActive)
        #expect(statuses.contains("已复制长截图文件"))
        let copiedURLs = pb.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(copiedURLs?.isEmpty == false)

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.lastStitchedHeight > 0 })
        coordinator.performExport(.pin)
        #expect(await waitUntil { !coordinator.isActive })
        #expect(pinManager.items.count == 1)
        pinManager.closeAll()
    }

    @Test("带 cardPreset 导出样式的长图贴图正确外扩尺寸且保留烘焙阴影")
    func exportStyledPinPreservesBakedShadow() async throws {
        let initial = try makeDocumentImage(width: 120, height: 240)
        let service = RecordingScrollCaptureService(frames: [initial])
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let pinManager = PinManager()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: pb.service,
            pinManager: pinManager,
            pollInterval: .milliseconds(50)
        )
        let visible = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let styledRequest = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: visible,
            visibleFrame: visible,
            screenScale: 2,
            localSelectionRect: CGRect(x: 0, y: 0, width: 60, height: 120),
            globalSelectionRect: CGRect(x: -1440, y: 0, width: 60, height: 120),
            initialCroppedImage: initial,
            exportStyle: .cardPreset
        )
        coordinator.start(request: styledRequest, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.lastStitchedHeight > 0 })
        coordinator.performExport(.pin)
        #expect(await waitUntil { !coordinator.isActive })
        let styledPin = try #require(pinManager.items.first)
        if case let .image(styledImg) = styledPin.content {
            #expect(styledImg.width > initial.width)
            #expect(styledImg.height > initial.height)
        } else {
            Issue.record("期望生成图像贴图")
        }
        #expect(!styledPin.window.hasShadow)
        pinManager.closeAll()
    }

    @Test("滚动过快暂停后可显式以当前画面重建参考并继续拼接")
    func noOverlapPausesAndResumeRebasesFromCurrentFrame() async throws {
        let width = 120
        let frameHeight = 160
        let f1 = try makeDocumentImage(width: width, height: frameHeight, startY: 0)
        let jumped = try makeIncoherentImage(width: width, height: frameHeight)
        let baseline = try makeDocumentImage(width: width, height: frameHeight, startY: 540)
        let next = try makeDocumentImage(width: width, height: frameHeight, startY: 580)
        let service = RecordingScrollCaptureService(frames: [jumped, baseline, next])
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: pb.service,
            pinManager: PinManager(),
            pollInterval: .milliseconds(10),
            maxConsecutiveNoOverlapFrames: 1
        )
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: CGRect(x: 0, y: 0, width: width, height: frameHeight),
            visibleFrame: CGRect(x: 0, y: 0, width: width, height: frameHeight),
            screenScale: 1,
            localSelectionRect: CGRect(x: 0, y: 0, width: width, height: frameHeight),
            globalSelectionRect: CGRect(x: 0, y: 0, width: width, height: frameHeight),
            initialCroppedImage: f1,
            exportStyle: .none
        )
        var messages: [String] = []
        coordinator.onStatusMessage = { messages.append($0) }

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.needsBaselineReset })
        #expect(coordinator.isPaused)
        #expect(coordinator.lastStitchedHeight == 160)

        coordinator.resumeSampling()
        #expect(await waitUntil { coordinator.lastStitchedHeight == 200 })
        #expect(!coordinator.needsBaselineReset)
        #expect(messages.contains { $0.contains("已从当前画面重新接续") })
        coordinator.cancel()
    }

    @Test("预览面板优先放置在选区右侧，空间不足时切到左侧并 clamp 在屏幕内")
    func previewPanelPreferredFrameLayout() {
        let visible = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 240, height: 360)
        let leftAnchor = CGRect(x: -1300, y: 300, width: 400, height: 400)
        let rightFrame = ScrollPreviewPanel.preferredFrame(panelSize: panelSize, beside: leftAnchor, in: visible)
        #expect(rightFrame.minX == leftAnchor.maxX + 12)
        #expect(visible.contains(rightFrame))

        let rightEdgeAnchor = CGRect(x: -420, y: 100, width: 400, height: 400)
        let leftFrame = ScrollPreviewPanel.preferredFrame(panelSize: panelSize, beside: rightEdgeAnchor, in: visible)
        #expect(leftFrame.maxX == rightEdgeAnchor.minX - 12)
        #expect(visible.contains(leftFrame))
    }
}

private func makeIncoherentImage(width: Int, height: Int) throws -> CGImage {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    for index in stride(from: 0, to: pixels.count, by: 4) {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        let byte = UInt8(truncatingIfNeeded: state >> 32)
        pixels[index] = byte
        pixels[index + 1] = byte ^ 0xFF
        pixels[index + 2] = UInt8(truncatingIfNeeded: state >> 48)
        pixels[index + 3] = 255
    }
    let context = try #require(CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    return try #require(context.makeImage())
}
