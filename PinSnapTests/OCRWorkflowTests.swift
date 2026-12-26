import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
private final class OCRStubPermissionService: ScreenCapturePermissionProviding {
    let isGranted: Bool
    init(isGranted: Bool = true) { self.isGranted = isGranted }
    @discardableResult
    func requestAccess() -> Bool { isGranted }
    func openSystemSettings() -> Bool { true }
}

private struct OCRStubScreenCaptureService: ScreenCapturing {
    let image: CGImage

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        image
    }

    func captureRegion(
        displayID _: CGDirectDisplayID,
        sourceRect _: CGRect,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        image
    }
}

@MainActor
private struct OCRWorkflowFixture {
    let board: NSPasteboard
    let pasteboard: PasteboardService
    let ocrService: ControlledOCRService
    let coordinator: OCRTaskCoordinator
    let manager: CaptureManager
    let changeCountBox: Box<Int>

    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    static func make(
        warmupCoordinator: OCRWarmupCoordinator? = nil
    ) async throws -> OCRWorkflowFixture {
        let board = NSPasteboard(name: .init("PinSnapTests.OCR.\(UUID().uuidString)"))
        board.clearContents()
        board.setString("initial-clipboard", forType: .string)
        let changeCountBox = Box(10)
        let pasteboard = PasteboardService(
            pasteboard: board,
            changeCountProvider: { changeCountBox.value }
        )
        let ocrService = ControlledOCRService()
        let coordinator = OCRTaskCoordinator(
            ocrService: ocrService,
            pasteboardService: pasteboard,
            warmupCoordinator: warmupCoordinator
        )
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(
            data: nil,
            width: 200,
            height: 120,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let screenImage = try #require(context.makeImage())
        let captureService = OCRStubScreenCaptureService(image: screenImage)
        let manager = CaptureManager(
            permissionService: OCRStubPermissionService(isGranted: true),
            screenCaptureService: captureService,
            pasteboardService: pasteboard,
            pinManager: PinManager(),
            ocrService: ocrService,
            ocrCoordinator: coordinator
        )
        manager.ordersOverlayFront = false
        manager.screenSnapshotProvider = {
            CaptureScreenSnapshot(frame: CGRect(x: 0, y: 0, width: 200, height: 120), scale: 1, displayID: 1)
        }
        return OCRWorkflowFixture(
            board: board,
            pasteboard: pasteboard,
            ocrService: ocrService,
            coordinator: coordinator,
            manager: manager,
            changeCountBox: changeCountBox
        )
    }

    func cleanup() {
        board.releaseGlobally()
    }

    func startSessionWithSelection(
        _ rect: CGRect = CGRect(x: 10, y: 10, width: 80, height: 50)
    ) async throws -> CaptureSession {
        manager.startCapture()
        let started = await waitUntil { manager.activeSession != nil }
        #expect(started)
        let session = try #require(manager.activeSession)
        session.selectionView.selectionRect = rect
        return session
    }
}

@MainActor
private func waitUntil(
    timeout: TimeInterval = 2.0,
    condition: @MainActor () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

@MainActor
struct OCRWorkflowTests {
    @Test("PasteboardService.writeStringIfUnchanged refuses to overwrite newer clipboard contents")
    func writeStringIfUnchangedGuardsClipboard() {
        let board = NSPasteboard(name: .init("PinSnapTests.OCRString.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("original", forType: .string)
        var count = 5
        let service = PasteboardService(pasteboard: board, changeCountProvider: { count })

        #expect(service.writeStringIfUnchanged("", expectedChangeCount: 5) == .failed)
        #expect(board.string(forType: .string) == "original")

        #expect(service.writeStringIfUnchanged("ocr-text", expectedChangeCount: 5) == .written)
        #expect(board.string(forType: .string) == "ocr-text")

        board.clearContents()
        board.setString("user-new-copy", forType: .string)
        count += 1
        #expect(service.writeStringIfUnchanged("stale-ocr", expectedChangeCount: 5) == .superseded)
        #expect(board.string(forType: .string) == "user-new-copy")
    }

    @Test("Detached capture OCR closes overlay immediately and does not overwrite clipboard changed during OCR")
    func detachedCaptureOCRGuardsClipboardAndClosesOverlay() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        let gate = OCRTestGate()
        await fixture.ocrService.enqueue(.gated(gate, .success("late-ocr-text")))

        var progressMessages: [String] = []
        var statusMessages: [String] = []
        fixture.manager.onOCRProgressMessage = { progressMessages.append($0) }
        fixture.manager.onStatusMessage = { statusMessages.append($0) }

        let session = try await fixture.startSessionWithSelection()
        fixture.manager.handleOCR(from: session)

        #expect(fixture.manager.activeSession == nil)
        #expect(session.isFinished)
        #expect(fixture.manager.isOCRInProgress)
        #expect(progressMessages == [L10n.tr("capture.ocr.progress")])

        let ocrStarted = await waitUntil { await fixture.ocrService.calls.count == 1 }
        #expect(ocrStarted)

        // User copies newer content in another app while OCR runs in the background.
        fixture.board.clearContents()
        fixture.board.setString("user-copied-password", forType: .string)
        fixture.changeCountBox.value += 1

        await gate.release()
        let finished = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(finished)

        #expect(fixture.board.string(forType: .string) == "user-copied-password")
        #expect(statusMessages == [L10n.tr("common.ocrSuperseded")])
        #expect(fixture.manager.lastRegion == nil)
    }

    @Test("Detached capture OCR releases CaptureSession immediately and survives starting and cancelling a new session")
    func detachedOCRReleasesSessionAndSurvivesNewSession() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        let gate = OCRTestGate()
        await fixture.ocrService.enqueue(.gated(gate, .success("survived-text")))

        var statusMessages: [String] = []
        fixture.manager.onStatusMessage = { statusMessages.append($0) }

        weak var weakSession: CaptureSession?
        do {
            let session = try await fixture.startSessionWithSelection()
            weakSession = session
            fixture.manager.handleOCR(from: session)
        }

        #expect(fixture.manager.activeSession == nil)
        #expect(weakSession == nil)

        // Start a second capture session and cancel it while the detached OCR is still in flight.
        fixture.manager.startCapture()
        let secondStarted = await waitUntil { fixture.manager.activeSession != nil }
        #expect(secondStarted)
        fixture.manager.cancelActiveSession()
        #expect(fixture.manager.activeSession == nil)
        #expect(fixture.manager.isOCRInProgress)

        await gate.release()
        let done = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(done)

        #expect(fixture.board.string(forType: .string) == "survived-text")
        #expect(statusMessages == [L10n.tr("common.ocrCopied")])
        #expect(fixture.manager.lastRegion != nil)
    }

    @Test("Capture OCR and Pin OCR sharing OCRTaskCoordinator cancel each other without stale overwrites")
    func captureAndPinOCRMutuallyCancel() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        let firstGate = OCRTestGate()
        await fixture.ocrService.enqueue(.gated(firstGate, .success("stale-capture-ocr")))
        await fixture.ocrService.enqueue(.text("fresh-pin-ocr"))

        let session = try await fixture.startSessionWithSelection()
        fixture.manager.handleOCR(from: session)
        let firstStarted = await waitUntil { await fixture.ocrService.calls.count == 1 }
        #expect(firstStarted)

        var pinOutcomes: [OCRTaskOutcome] = []
        let pinImage = try #require(OCRService.makeWarmupImage())
        fixture.coordinator.run(image: pinImage) { pinOutcomes.append($0) }

        let finished = await waitUntil { !fixture.coordinator.isRunning }
        #expect(finished)
        let firstCancelled = await waitUntil { await fixture.ocrService.cancelledCount == 1 }
        #expect(firstCancelled)

        #expect(pinOutcomes == [.copied])
        #expect(fixture.board.string(forType: .string) == "fresh-pin-ocr")
    }

    @Test("handleOCR is ignored when save is in progress, and noTextFound keeps history without overwriting lastRegion")
    func saveInProgressBlocksOCRAndNoTextPreservesLastRegion() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        let session = try await fixture.startSessionWithSelection()
        session.isSaveInProgress = true
        fixture.manager.handleOCR(from: session)
        #expect(fixture.manager.activeSession === session)
        #expect(!fixture.manager.isOCRInProgress)

        // Establish a known healthy lastRegion first via a successful copy.
        session.isSaveInProgress = false
        let initialRect = CGRect(x: 15, y: 20, width: 60, height: 40)
        session.selectionView.selectionRect = initialRect
        fixture.manager.recordLastRegionIfValid(session: session, displayID: 1)
        let savedRegion = try #require(fixture.manager.lastRegion)

        await fixture.ocrService.enqueue(.noText)
        var statuses: [String] = []
        fixture.manager.onStatusMessage = { statuses.append($0) }
        session.selectionView.selectionRect = CGRect(x: 50, y: 50, width: 40, height: 30)
        fixture.manager.handleOCR(from: session)

        let done = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(done)
        #expect(fixture.manager.lastRegion == savedRegion)
        #expect(fixture.manager.historyStore.count == 1)
        #expect(statuses == [L10n.tr("common.ocrNone")])
    }

    @Test("OCR failure dismisses persistent progress and reports an explicit error")
    func failedOCRReportsErrorAndDismissesProgress() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        await fixture.ocrService.enqueue(.failure("vision boom"))

        var dismissed = false
        var errors: [String] = []
        fixture.manager.onOCRProgressDismissed = { dismissed = true }
        fixture.manager.onCaptureError = { errors.append($0) }

        let session = try await fixture.startSessionWithSelection()
        fixture.manager.handleOCR(from: session)

        let done = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(done)
        #expect(dismissed)
        #expect(errors == [L10n.tr("capture.ocr.failed")])
    }

    @Test("handleOCR commits valid exact-size input and rejects invalid exact-size input without closing session")
    func handleOCRCommitsExactSizeBeforeCropping() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        await fixture.ocrService.enqueue(.text("exact"))

        let session = try await fixture.startSessionWithSelection(CGRect(x: 10, y: 10, width: 80, height: 50))
        session.selectionView.beginExactSizeInput()
        session.selectionView.exactSizeWidthField?.stringValue = "0"
        session.selectionView.exactSizeHeightField?.stringValue = "abc"
        fixture.manager.handleOCR(from: session)
        #expect(fixture.manager.activeSession === session)
        #expect(session.selectionView.isEditingExactSize)
        #expect(!fixture.manager.isOCRInProgress)

        session.selectionView.exactSizeWidthField?.stringValue = "44"
        session.selectionView.exactSizeHeightField?.stringValue = "30"
        fixture.manager.handleOCR(from: session)
        let done = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(done)

        let call = try #require(await fixture.ocrService.calls.first)
        #expect(call.width == 44)
        #expect(call.height == 30)
    }

    @Test("Late detached OCR success does not overwrite newer lastRegion updated by subsequent pin session")
    func lateOCRDoesNotOverwriteNewerPinLastRegion() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        let gate = OCRTestGate()
        await fixture.ocrService.enqueue(.gated(gate, .success("late-region-a")))

        let sessionA = try await fixture.startSessionWithSelection(CGRect(x: 10, y: 10, width: 40, height: 30))
        fixture.manager.handleOCR(from: sessionA)
        let started = await waitUntil { await fixture.ocrService.calls.count == 1 }
        #expect(started)

        // Pinning region B updates lastRegion without changing pasteboard changeCount.
        let rectB = CGRect(x: 80, y: 40, width: 60, height: 50)
        let sessionB = try await fixture.startSessionWithSelection(rectB)
        #expect(sessionB.finish(reason: .pin))
        let regionB = try #require(fixture.manager.lastRegion)
        #expect(regionB.globalAppKitRect == rectB)

        await gate.release()
        let done = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(done)

        #expect(fixture.board.string(forType: .string) == "late-region-a")
        #expect(fixture.manager.lastRegion == regionB)
    }

    @Test("Replacing capture OCR keeps the newest persistent progress and dismisses it explicitly on success")
    func captureOCRReplacementAndSuccessProgressLifecycle() async throws {
        let fixture = try await OCRWorkflowFixture.make()
        defer { fixture.cleanup() }
        let firstGate = OCRTestGate()
        await fixture.ocrService.enqueue(.gated(firstGate, .success("stale")))
        await fixture.ocrService.enqueue(.text("fresh-ocr"))

        var progressVisible = false
        fixture.manager.onOCRProgressMessage = { _ in progressVisible = true }
        fixture.manager.onOCRProgressDismissed = { progressVisible = false }

        let firstSession = try await fixture.startSessionWithSelection()
        fixture.manager.handleOCR(from: firstSession)
        let firstStarted = await waitUntil { await fixture.ocrService.calls.count == 1 }
        #expect(firstStarted)
        #expect(progressVisible)

        let secondSession = try await fixture.startSessionWithSelection()
        fixture.manager.handleOCR(from: secondSession)

        #expect(fixture.manager.isOCRInProgress)
        #expect(progressVisible)

        await firstGate.release()
        let done = await waitUntil { !fixture.manager.isOCRInProgress }
        #expect(done)
        #expect(!progressVisible)
        #expect(fixture.board.string(forType: .string) == "fresh-ocr")
    }
}
