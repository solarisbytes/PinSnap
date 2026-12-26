import AppKit
import CoreVideo
@testable import PinSnap
import ScreenCaptureKit
import Testing

@MainActor
struct ScrollCaptureCoordinatorTests {
    @Test("Frame status filter processes only .complete and maps idle/started/suspended/stopped explicitly")
    func streamFrameStatusMapping() {
        typealias Source = SCStreamScrollFrameSource
        #expect(Source.evaluateFrameStatus(rawStatus: 0, hasImageBuffer: true) == .process)
        #expect(Source.evaluateFrameStatus(rawStatus: 0, hasImageBuffer: false) == .ignore)
        #expect(Source.evaluateFrameStatus(rawStatus: 1, hasImageBuffer: false) == .ignore) // .idle
        #expect(Source.evaluateFrameStatus(rawStatus: 4, hasImageBuffer: false) == .ignore) // .started
        #expect(Source.evaluateFrameStatus(rawStatus: 3, hasImageBuffer: true) == .suspended) // .suspended
        #expect(Source.evaluateFrameStatus(rawStatus: 5, hasImageBuffer: true) == .stopped) // .stopped
        #expect(Source.evaluateFrameStatus(rawStatus: 999, hasImageBuffer: true) == .ignore)
    }

    @Test(
        "Dynamically excludes self/toast windows, push hook updates in place, cancel idempotent and ignores late frames"
    )
    func dynamicExclusionsPushHookAndIdempotentCancel() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 120))
        let scrolled = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 120, startY: 30))
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        var toastNumbers = [98765]
        coordinator.extraExcludedWindowNumbersProvider = { toastNumbers }
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        var endedCount = 0
        coordinator.onDidEnd = { endedCount += 1 }
        let request = makeScrollRequest(image: initial)
        coordinator.start(request: request, copyAsFileEnabled: false)
        coordinator.start(request: request, copyAsFileEnabled: false) // duplicate start ignored
        #expect(coordinator.isActive)
        #expect(mock.startCount <= 1)

        #expect(await waitForScrollCondition { mock.startCount == 1 })
        let excluded = coordinator.currentExcludedWindowNumbers()
        let borderNumber = try unwrapScrollRequired(coordinator.borderWindow?.windowNumber)
        let panelNumber = try unwrapScrollRequired(coordinator.previewPanel?.windowNumber)
        #expect(excluded.contains(borderNumber))
        #expect(excluded.contains(panelNumber))
        #expect(excluded.contains(98765))

        // Mid-stream toast appearance triggers push-driven updateExcludedWindowNumbers on active source.
        toastNumbers = [555_111]
        coordinator.excludedWindowsDidChange()
        #expect(await waitForScrollCondition {
            mock.updatedExclusions.contains { $0.contains(555_111) && $0.contains(borderNumber) }
        })

        mock.emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        let samplingTask = coordinator.samplingTask
        coordinator.cancel()
        coordinator.cancel()
        await samplingTask?.value
        #expect(!coordinator.isActive)
        #expect(endedCount == 1)

        // Late frame callback from a stopped source is ignored by token invalidation.
        mock.emit(scrolled)
        #expect(coordinator.phase == .idle)
        #expect(!coordinator.isActive)
    }

    @Test(
        "starting disables export/Done and shows placeholder; first stream frame releases placeholder and enables ready"
    )
    func startingToReadyAndPlaceholderRelease() async throws {
        let initial = try unwrapScrollRequired(makeScrollDocumentPixelsImage(width: 120, height: 160))
        let mock = MockScrollFrameSource()
        let pb = makePasteboardService()
        defer { pb.store.cleanupAll() }
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: StubScreenCaptureService(),
            pasteboardService: pb.service,
            pinManager: PinManager()
        )
        coordinator.primaryFrameSourceFactory = { _, _ in mock }
        defer { coordinator.cancel() }
        coordinator.start(request: makeScrollRequest(image: initial), copyAsFileEnabled: false)
        #expect(coordinator.phase == .starting)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == false)
        #expect(coordinator.previewPanel?.isDoneActionEnabled == false)
        #expect(coordinator.activeRequest?.initialCroppedImage != nil)
        #expect(await waitForScrollCondition { mock.startCount == 1 })
        mock.emit(initial)
        #expect(await waitForScrollCondition { coordinator.phase == .ready })
        #expect(coordinator.activeRequest?.initialCroppedImage == nil)
        #expect(coordinator.previewPanel?.areExportActionsEnabled == true)
        #expect(coordinator.previewPanel?.isDoneActionEnabled == true)
        #expect(coordinator.lastStitchedHeight == 160)

        // One-click pin directly from ready without ever scrolling closes session and creates pin.
        coordinator.performExport(.pin)
        #expect(await waitForScrollCondition { !coordinator.isActive })
        coordinator.pinManager.closeAll()
    }

    @Test("Preview panel prefers right of selection, falls back left, and clamps within screen")
    func previewPanelPreferredFrameLayout() {
        let visible = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 240, height: 396)
        let leftAnchor = CGRect(x: -1300, y: 300, width: 400, height: 400)
        let rightFrame = ScrollPreviewPanel.preferredFrame(panelSize: panelSize, beside: leftAnchor, in: visible)
        #expect(rightFrame.minX == leftAnchor.maxX + 12)
        #expect(visible.contains(rightFrame))

        let rightEdgeAnchor = CGRect(x: -420, y: 100, width: 400, height: 400)
        let leftFrame = ScrollPreviewPanel.preferredFrame(panelSize: panelSize, beside: rightEdgeAnchor, in: visible)
        #expect(leftFrame.maxX == rightEdgeAnchor.minX - 12)
        #expect(visible.contains(leftFrame))
    }

    func makeScrollDocumentPixelsImage(width: Int, height: Int, startY: Int = 0) throws -> CGImage {
        let doc = makeScrollDocumentPixels(width: width, height: height + startY + 10, seedOffset: 0)
        return try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc,
            docWidth: width,
            startY: startY,
            frameHeight: height
        ))
    }
}

final class SourceBox {
    var items: [MockScrollFrameSource] = []
}

actor StubScreenCaptureService: ScreenCapturing {
    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw NSError(domain: "StubScreenCaptureService", code: 1)
    }
}

extension ScrollCapturePhase {
    var isInterruptedValue: Bool {
        if case .interrupted = self { return true }
        return false
    }
}
