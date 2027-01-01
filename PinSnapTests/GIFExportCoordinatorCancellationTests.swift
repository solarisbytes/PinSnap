import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
private final class FakeGIFCancellationProgressWindow: GIFExportProgressPresenting {
    var onCancel: (() -> Void)?
    var closeCount = 0

    func show() {}
    func update(progress _: Double) {}
    func close() { closeCount += 1 }
}

private final class GIFPanelOpenSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var didSignal = false
    private var continuation: CheckedContinuation<Void, Never>?

    func signal() {
        let pending = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            didSignal = true
            let current = continuation
            continuation = nil
            return current
        }
        pending?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeImmediately = lock.withLock { () -> Bool in
                if didSignal { return true }
                self.continuation = continuation
                return false
            }
            if resumeImmediately { continuation.resume() }
        }
    }
}

@MainActor
struct GIFExportCoordinatorCancellationTests {
    @Test("Idle cancel is a no-op and does not dismiss unrelated interval UI")
    func idleCancelIsNoOp() {
        let intervalCancels = TestLockBox(0)
        let coordinator = GIFExportCoordinator(
            progressWindowFactory: { FakeGIFCancellationProgressWindow() }
        )
        coordinator.intervalCanceller = { intervalCancels.update { $0 += 1 } }
        coordinator.cancelExport()
        #expect(intervalCancels.get() == 0 && !coordinator.isExporting)
    }

    @Test("Cancel while the save panel is pending closes it and never starts encoding")
    func cancelPendingPanel() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let exportCount = TestLockBox(0)
        let panelOpened = GIFPanelOpenSignal()
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, targetURL, _, _ in
                exportCount.update { $0 += 1 }
                return GIFExportResult(url: targetURL, frameCount: 1)
            },
            progressWindowFactory: { FakeGIFCancellationProgressWindow() }
        )
        coordinator.sourceDurationProvider = { _ in 2 }
        coordinator.panelRunner = { _, _ in panelOpened.signal() }
        coordinator.exportLastRecording(from: sourceURL)
        await panelOpened.wait()
        coordinator.cancelExport()
        await coordinator.waitForCurrentExport()
        #expect(exportCount.get() == 0 && !coordinator.isExporting)
    }

    @Test("Export failure closes the progress window before presenting the error")
    func failureClosesProgressBeforeError() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let progress = FakeGIFCancellationProgressWindow()
        let errorCount = TestLockBox(0)
        let progressClosedBeforeError = TestLockBox(false)
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, _, _, _ in
                throw NSError(domain: "GIFExportCoordinatorCancellationTests", code: 1)
            },
            progressWindowFactory: { progress }
        )
        coordinator.sourceDurationProvider = { _ in 2 }
        coordinator.panelRunner = { _, completion in
            completion(root.appendingPathComponent("result.gif"))
        }
        coordinator.onError = { _, _ in
            errorCount.update { $0 += 1 }
            progressClosedBeforeError.update { $0 = progress.closeCount >= 1 }
        }
        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        #expect(errorCount.get() == 1 && progressClosedBeforeError.get() && !coordinator.isExporting)
    }
}
