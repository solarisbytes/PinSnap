import CoreGraphics
import Foundation

enum OCRTaskOutcome: Equatable, Sendable {
    case copied
    case superseded
    case noTextFound
    case clipboardWriteFailed
    case failed
    case cancelled
}

/// Coordinates background OCR requests across both capture and pin workflows so a newer OCR always cancels an older
/// in-flight request, late results never overwrite newer pasteboard contents, and app termination converges cleanly.
@MainActor
final class OCRTaskCoordinator {
    private let ocrService: OCRRecognizing
    private let pasteboardService: PasteboardService
    private let warmupCoordinator: OCRWarmupCoordinator?
    private var activeTask: Task<Void, Never>?
    private var activeRequestID: UInt64 = 0
    private var activeCompletion: ((OCRTaskOutcome) -> Void)?

    var isRunning: Bool { activeTask != nil }
    var onRunningStateChanged: ((Bool) -> Void)?

    init(
        ocrService: OCRRecognizing,
        pasteboardService: PasteboardService,
        warmupCoordinator: OCRWarmupCoordinator? = nil
    ) {
        self.ocrService = ocrService
        self.pasteboardService = pasteboardService
        self.warmupCoordinator = warmupCoordinator
    }

    func run(
        image: CGImage,
        onCompletion: @escaping @MainActor (OCRTaskOutcome) -> Void
    ) {
        warmupCoordinator?.cancelWarmup()
        let previousTask = activeTask
        let previousCompletion = activeCompletion
        activeTask = nil
        activeCompletion = nil
        activeRequestID &+= 1
        let teardownRequestID = activeRequestID
        previousTask?.cancel()
        previousCompletion?(.cancelled)

        // Completion callbacks may synchronously call cancel() or run(); never overwrite that newer decision.
        guard activeRequestID == teardownRequestID, activeTask == nil else { return }

        activeRequestID &+= 1
        let requestID = activeRequestID
        let expectedChangeCount = pasteboardService.changeCount
        activeCompletion = onCompletion

        activeTask = Task { [weak self] in
            guard let self, let outcome = await executeRecognition(
                image: image,
                requestID: requestID,
                expectedChangeCount: expectedChangeCount
            ) else {
                return
            }
            finishRequest(requestID: requestID, outcome: outcome)
        }
        onRunningStateChanged?(true)
    }

    private func executeRecognition(
        image: CGImage,
        requestID: UInt64,
        expectedChangeCount: Int
    ) async -> OCRTaskOutcome? {
        do {
            let text = try await ocrService.recognizeText(in: image)
            guard !Task.isCancelled, activeRequestID == requestID else { return nil }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .noTextFound }
            warmupCoordinator?.markWarmedBySuccessfulOCR()
            return commitToPasteboard(text: text, expectedChangeCount: expectedChangeCount)
        } catch is CancellationError {
            return activeRequestID == requestID ? .cancelled : nil
        } catch OCRError.noTextFound {
            return (!Task.isCancelled && activeRequestID == requestID) ? .noTextFound : nil
        } catch {
            return (!Task.isCancelled && activeRequestID == requestID) ? .failed : nil
        }
    }

    private func commitToPasteboard(text: String, expectedChangeCount: Int) -> OCRTaskOutcome {
        switch pasteboardService.writeStringIfUnchanged(text, expectedChangeCount: expectedChangeCount) {
        case .written:
            .copied
        case .superseded:
            .superseded
        case .failed:
            .clipboardWriteFailed
        }
    }

    private func finishRequest(requestID: UInt64, outcome: OCRTaskOutcome) {
        guard activeRequestID == requestID else { return }
        let completion = activeCompletion
        activeCompletion = nil
        activeTask = nil
        onRunningStateChanged?(false)
        completion?(outcome)
    }

    func cancel() {
        activeRequestID &+= 1
        guard activeTask != nil else { return }
        let task = activeTask
        let completion = activeCompletion
        activeTask = nil
        activeCompletion = nil
        task?.cancel()
        onRunningStateChanged?(false)
        completion?(.cancelled)
    }
}
