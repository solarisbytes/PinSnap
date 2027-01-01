import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct ModalPanelAndStagingTests {
    @Test("AsyncModalPanelSession completes once for off-main-thread callbacks and guards reuse")
    func modalSessionHandlesOffMainThreadCallbackAndReuse() async {
        let expected = URL(fileURLWithPath: "/tmp/pinsnap-modal-test.png")
        var finishCount = 0
        var completeCount = 0
        let session = AsyncModalPanelSession(panel: NSSavePanel()) {
            completeCount += 1
        }

        let firstResult = await session.run(panelRunner: { _, completion in
            DispatchQueue.global(qos: .userInitiated).async {
                completion(expected)
                completion(nil)
            }
        }, onFinish: {
            finishCount += 1
        })

        #expect(firstResult == expected)
        #expect(session.isCompleted)
        #expect(finishCount == 1)
        #expect(completeCount == 1)

        // Re-running a completed session returns nil immediately without hanging or re-invoking cleanup.
        let secondResult = await session.run(panelRunner: { _, _ in
            Issue.record("Completed session must not re-invoke panelRunner")
        }, onFinish: {
            finishCount += 1
        })
        #expect(secondResult == nil)
        #expect(finishCount == 1)
        #expect(completeCount == 1)
    }

    @Test("AsyncModalPanelSession resolves pre-cancelled tasks and external completion cleanly")
    func modalSessionHandlesPreCancelledTaskAndExternalComplete() async {
        var preCancelFinish = 0
        var preCancelComplete = 0
        let preCancelled = AsyncModalPanelSession(panel: NSSavePanel()) {
            preCancelComplete += 1
        }
        let cancelledTask = Task { @MainActor () -> URL? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await preCancelled.run(panelRunner: { _, _ in
                Issue.record("Pre-cancelled session must not present panel")
            }, onFinish: {
                preCancelFinish += 1
            })
        }
        let preResult = await cancelledTask.value
        #expect(preResult == nil)
        #expect(preCancelled.isCompleted)
        #expect(preCancelFinish == 1)
        #expect(preCancelComplete == 1)

        var externalOrder: [String] = []
        let external = AsyncModalPanelSession(panel: NSSavePanel()) {
            externalOrder.append("complete")
        }
        let started = AsyncTestLatch()
        let activeTask = Task { @MainActor () -> URL? in
            await external.run(panelRunner: { _, _ in
                Task { await started.signal() }
            }, onFinish: {
                externalOrder.append("finish")
            })
        }
        await started.wait()
        external.complete(nil, closePanel: true)
        external.complete(URL(fileURLWithPath: "/tmp/ignored.png"))
        let externalResult = await activeTask.value
        #expect(externalResult == nil)
        #expect(externalOrder == ["finish", "complete"])
    }

    @Test("StagingFileSupport.cleanOrphanFiles refuses empty suffix so regular files are never wiped")
    func stagingCleanupRefusesEmptySuffix() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapStagingGuard-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try StagingFileSupport.makeStagingDirectory(dir)
        let keep = dir.appendingPathComponent("keep.mp4")
        try Data("hello".utf8).write(to: keep)

        let removed = StagingFileSupport.cleanOrphanFiles(in: dir, suffix: "")
        #expect(removed == 0)
        #expect(FileManager.default.fileExists(atPath: keep.path))
    }
}
