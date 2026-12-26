import AppKit
import CoreGraphics
import Foundation
import os
@testable import PinSnap
import Testing

actor OCRTestGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Error>] = []

    func wait() async throws {
        if released {
            try Task.checkCancellation()
            return
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if released {
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                }
            }
        } onCancel: {
            Task { await self.cancelAll() }
        }
    }

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    private func cancelAll() {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume(throwing: CancellationError())
        }
    }
}

actor ControlledOCRService: OCRRecognizing {
    struct CallRecord: Sendable {
        let width: Int
        let height: Int
        let priority: TaskPriority
    }

    enum Response: Sendable {
        case text(String)
        case noText
        case failure(String)
        case gated(OCRTestGate, Result<String, OCRError>)
    }

    private var responses: [Response] = []
    private(set) var calls: [CallRecord] = []
    private(set) var cancelledCount = 0

    func enqueue(_ response: Response) {
        responses.append(response)
    }

    func recognizeText(in image: CGImage, priority: TaskPriority) async throws -> String {
        calls.append(CallRecord(width: image.width, height: image.height, priority: priority))
        let next = responses.isEmpty ? .text("recognized") : responses.removeFirst()
        switch next {
        case let .text(value):
            try Task.checkCancellation()
            return value
        case .noText:
            try Task.checkCancellation()
            throw OCRError.noTextFound
        case let .failure(message):
            try Task.checkCancellation()
            throw OCRError.recognitionFailed(message)
        case let .gated(gate, result):
            do {
                try await gate.wait()
            } catch is CancellationError {
                cancelledCount += 1
                throw CancellationError()
            }
            try Task.checkCancellation()
            return try result.get()
        }
    }
}

@MainActor
private func waitForCondition(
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
struct OCRWarmupTests {
    @Test("OCRWarmupCoordinator persists signature only after non-empty recognition and re-runs on signature change")
    func warmupCoordinatorGatesOnSignatureAndNonEmptyResult() async throws {
        let suiteName = "PinSnapTests.OCRWarmup.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let ocrService = ControlledOCRService()
        var signature = "26B131|accurate|lc:1|zh-Hans,zh-Hant,en-US"
        let coordinator = OCRWarmupCoordinator(
            ocrService: ocrService,
            defaults: defaults,
            signatureProvider: { signature }
        )

        // First attempt finds no text: must NOT poison UserDefaults.
        await ocrService.enqueue(.noText)
        coordinator.scheduleWarmupIfNeeded(delay: .zero)
        let firstFinished = await waitForCondition { !coordinator.isWarmingUp }
        #expect(firstFinished)
        #expect(coordinator.needsWarmup)

        // Second attempt recognizes sample text: persists signature and runs at .utility priority.
        await ocrService.enqueue(.text("A"))
        coordinator.scheduleWarmupIfNeeded(delay: .zero)
        let secondFinished = await waitForCondition { !coordinator.isWarmingUp }
        #expect(secondFinished)
        #expect(!coordinator.needsWarmup)
        let calls = await ocrService.calls
        #expect(calls.count == 2)
        #expect(calls.last?.priority == .utility)

        // Subsequent launch on the same signature skips warmup completely.
        coordinator.scheduleWarmupIfNeeded(delay: .zero)
        #expect(!coordinator.isWarmingUp)
        #expect(await ocrService.calls.count == 2)

        // Updating OS build / config signature invalidates the gate.
        signature = "27A100|accurate|lc:1|zh-Hans,zh-Hant,en-US"
        #expect(coordinator.needsWarmup)
    }

    @Test("Real OCR cancels an in-flight warmup and marks the signature warmed on success")
    func realOCRCancelsWarmupAndMarksSignatureWarmed() async throws {
        let suiteName = "PinSnapTests.OCRWarmupCancel.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let ocrService = ControlledOCRService()
        let warmupGate = OCRTestGate()
        await ocrService.enqueue(.gated(warmupGate, .success("warmup")))
        await ocrService.enqueue(.text("real-user-text"))

        let warmupCoordinator = OCRWarmupCoordinator(
            ocrService: ocrService,
            defaults: defaults,
            signatureProvider: { "26B131|sig" }
        )
        let board = NSPasteboard(name: .init("PinSnapTests.WarmupReal.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let pasteboard = PasteboardService(pasteboard: board)
        let taskCoordinator = OCRTaskCoordinator(
            ocrService: ocrService,
            pasteboardService: pasteboard,
            warmupCoordinator: warmupCoordinator
        )

        warmupCoordinator.scheduleWarmupIfNeeded(delay: .zero)
        let warmupStarted = await waitForCondition { await ocrService.calls.count == 1 }
        #expect(warmupStarted)

        var outcomes: [OCRTaskOutcome] = []
        let sampleImage = try #require(OCRService.makeWarmupImage())
        taskCoordinator.run(image: sampleImage) { outcomes.append($0) }

        let done = await waitForCondition { !taskCoordinator.isRunning && !warmupCoordinator.isWarmingUp }
        #expect(done)

        #expect(outcomes == [.copied])
        #expect(await ocrService.cancelledCount == 1)
        #expect(!warmupCoordinator.needsWarmup)
        #expect(board.string(forType: .string) == "real-user-text")
    }

    @Test("OCRWarmupCoordinator runs Vision worker at utility priority without main-thread escalation")
    func warmupRunsWorkerAtUtilityPriority() async throws {
        let suiteName = "PinSnapTests.OCRWarmupPriority.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let observedPriority = OSAllocatedUnfairLock<TaskPriority?>(initialState: nil)
        let service = OCRService(
            languageCache: OCRLanguageCache(),
            supportedLanguagesProvider: { ["zh-Hans", "en-US"] },
            requestPerformer: { _, _ in
                observedPriority.withLock { $0 = Task.currentPriority }
                throw OCRError.noTextFound
            }
        )
        let coordinator = OCRWarmupCoordinator(
            ocrService: service,
            defaults: defaults,
            signatureProvider: { "26B131|priority-test" }
        )

        let callerTask = Task(priority: .userInitiated) { @MainActor in
            coordinator.scheduleWarmupIfNeeded(delay: .zero)
        }
        await callerTask.value
        let finished = await waitForCondition { !coordinator.isWarmingUp }
        #expect(finished)
        #expect(observedPriority.withLock { $0 } == .utility)
    }

    @Test("Explicit OCRTaskCoordinator.cancel stops in-flight OCR and prevents clipboard modification")
    func explicitCancelStopsOCRAndPreservesClipboard() async throws {
        let board = NSPasteboard(name: .init("PinSnapTests.OCRExplicitCancel.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("keep-me", forType: .string)

        let ocrService = ControlledOCRService()
        let gate = OCRTestGate()
        await ocrService.enqueue(.gated(gate, .success("late-cancelled-text")))
        let coordinator = OCRTaskCoordinator(
            ocrService: ocrService,
            pasteboardService: PasteboardService(pasteboard: board)
        )

        var runningStates: [Bool] = []
        var outcomes: [OCRTaskOutcome] = []
        coordinator.onRunningStateChanged = { runningStates.append($0) }

        let image = try #require(OCRService.makeWarmupImage())
        coordinator.run(image: image) { outcomes.append($0) }
        let started = await waitForCondition { await ocrService.calls.count == 1 }
        #expect(started)

        coordinator.cancel()
        await gate.release()

        #expect(!coordinator.isRunning)
        #expect(runningStates == [true, false])
        #expect(outcomes == [.cancelled])
        #expect(board.string(forType: .string) == "keep-me")
    }

    @Test("AppDelegate.showAlert degrades to active session hint instead of running modal NSAlert under overlay")
    func showAlertDegradesToSessionHintDuringActiveCapture() throws {
        let delegate = AppDelegate()
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(
            data: nil,
            width: 120,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 120, height: 80), image: image)
        delegate.captureManager.ordersOverlayFront = false
        delegate.captureManager.configureAndStartSession(session)
        defer { delegate.captureManager.cancelActiveSession() }

        delegate.showAlert(title: "OCR Failed", message: "Synthetic error")
        #expect(!delegate.isShowingModalAlert)
        #expect(session.selectionView.hintText == L10n.format("common.titleMessage", "OCR Failed", "Synthetic error"))
        #expect(delegate.captureManager.activeSession === session)

        let url = try #require(URL(string: "https://example.com"))
        delegate.promptToOpenBarcodeURL(url)
        #expect(!delegate.isShowingModalAlert)
        #expect(session.selectionView.hintText == L10n.tr("pin.barcode.copiedLinkTip"))
    }

    @Test("StatusBarController preserves persistent OCR tooltip across refreshMenu and restores base tooltip on hide")
    func statusBarPersistentTooltipSurvivesRefreshMenu() {
        let controller = StatusBarController()
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [.capture: .defaultCapture],
                permissionGranted: true,
                hasActiveSession: false,
                isOCRInProgress: true,
                currentVersion: "0.3.2"
            )
        }
        controller.showPersistentStatusTooltip("Recognizing text…")
        controller.refreshMenu()
        #expect(controller.statusItem.button?.toolTip == "Recognizing text…")

        controller.hideStatusTooltip()
        #expect(controller.statusItem.button?.toolTip == controller.baseToolTip)
    }

    @Test("Transient status messages during in-flight OCR do not clear persistent tooltip state")
    func transientStatusPreservesPersistentTooltipUntilExplicitDismissal() {
        let controller = StatusBarController()
        controller.showPersistentStatusTooltip("Recognizing text…")
        controller.showTransientStatusTooltip("Copied")

        #expect(controller.persistentToolTip == "Recognizing text…")
        #expect(controller.statusItem.button?.toolTip == "Copied")

        controller.hideStatusTooltip()
        #expect(controller.persistentToolTip == nil)
        #expect(controller.statusItem.button?.toolTip == controller.baseToolTip)
    }

    @Test("Reentrant cancel from a replaced request's completion prevents the replacement task from starting")
    func reentrantCancelFromPreviousCompletionAbortsReplacement() throws {
        let board = NSPasteboard(name: .init("PinSnapTests.OCRReentrantCancel.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()

        let coordinator = OCRTaskCoordinator(
            ocrService: ControlledOCRService(),
            pasteboardService: PasteboardService(pasteboard: board)
        )
        let image = try #require(OCRService.makeWarmupImage())

        coordinator.run(image: image) { [weak coordinator] outcome in
            if outcome == .cancelled {
                coordinator?.cancel()
            }
        }
        coordinator.run(image: image) { _ in }

        #expect(!coordinator.isRunning)
    }

    @Test("Whitespace-only OCR text is treated as noTextFound and never overwrites the clipboard")
    func whitespaceOCROutcomePreservesClipboard() async throws {
        let board = NSPasteboard(name: .init("PinSnapTests.OCRWhitespace.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("keep-me", forType: .string)

        let ocrService = ControlledOCRService()
        await ocrService.enqueue(.text("  \n\t"))
        let coordinator = OCRTaskCoordinator(
            ocrService: ocrService,
            pasteboardService: PasteboardService(pasteboard: board)
        )
        var outcomes: [OCRTaskOutcome] = []
        let image = try #require(OCRService.makeWarmupImage())

        coordinator.run(image: image) { outcomes.append($0) }
        let done = await waitForCondition { !coordinator.isRunning }

        #expect(done)
        #expect(outcomes == [.noTextFound])
        #expect(board.string(forType: .string) == "keep-me")
    }

    @Test("Reentrant run from a replaced request's completion is not overwritten or orphaned")
    func reentrantRunFromPreviousCompletionIsNotOrphaned() async throws {
        let board = NSPasteboard(name: .init("PinSnapTests.OCRReentrantRun.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()

        let coordinator = OCRTaskCoordinator(
            ocrService: ControlledOCRService(),
            pasteboardService: PasteboardService(pasteboard: board)
        )
        let image = try #require(OCRService.makeWarmupImage())
        var reentrantCompleted = false
        var outerOutcomes: [OCRTaskOutcome] = []

        coordinator.run(image: image) { [weak coordinator] outcome in
            if outcome == .cancelled {
                coordinator?.run(image: image) { _ in reentrantCompleted = true }
            }
        }
        coordinator.run(image: image) { outerOutcomes.append($0) }

        let done = await waitForCondition { reentrantCompleted && !coordinator.isRunning }
        #expect(done)
        #expect(outerOutcomes.isEmpty)
    }
}
