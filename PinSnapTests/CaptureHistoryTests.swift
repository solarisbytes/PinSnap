import AppKit
import CoreGraphics
@testable import PinSnap
import Testing

@MainActor
struct CaptureHistoryTests {
    private func makeSolidImage(width: Int, height: Int, red: UInt8) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = red
            pixels[index + 1] = 100
            pixels[index + 2] = 150
            pixels[index + 3] = 255
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    @Test(
        "CaptureHistoryStore evicts FIFO by entry limit and byte budget, rejects oversized entries, and supports clear"
    )
    func storeEvictionAndBudget() throws {
        // Each 10x10 RGBA image = 400 bytes
        let img1 = try makeSolidImage(width: 10, height: 10, red: 10)
        let img2 = try makeSolidImage(width: 10, height: 10, red: 20)
        let img3 = try makeSolidImage(width: 10, height: 10, red: 30)
        let rect = CGRect(x: 0, y: 0, width: 10, height: 10)

        let countStore = CaptureHistoryStore(maxCount: 2, maxTotalBytes: 100_000)
        let e1 = CaptureHistoryEntry(croppedBaseImage: img1, localSelectionRect: rect, globalSelectionRect: rect)
        let e2 = CaptureHistoryEntry(croppedBaseImage: img2, localSelectionRect: rect, globalSelectionRect: rect)
        let e3 = CaptureHistoryEntry(croppedBaseImage: img3, localSelectionRect: rect, globalSelectionRect: rect)
        countStore.record(e1)
        countStore.record(e2)
        countStore.record(e3)
        #expect(countStore.count == 2)
        #expect(countStore.entries.map(\.id) == [e2.id, e3.id])

        let byteBudget = e1.estimatedByteCount * 2
        let byteStore = CaptureHistoryStore(maxCount: 10, maxTotalBytes: byteBudget)
        #expect(byteStore.record(e1))
        #expect(byteStore.record(e2))
        #expect(byteStore.record(e3))
        #expect(byteStore.totalBytes <= byteBudget)
        #expect(byteStore.entries.map(\.id) == [e2.id, e3.id])

        let oversized = try makeSolidImage(width: 30, height: 30, red: 40)
        let hugeEntry = CaptureHistoryEntry(
            croppedBaseImage: oversized,
            localSelectionRect: CGRect(x: 0, y: 0, width: 30, height: 30),
            globalSelectionRect: CGRect(x: 0, y: 0, width: 30, height: 30)
        )
        #expect(!byteStore.record(hugeEntry))
        #expect(byteStore.entries.map(\.id) == [e2.id, e3.id])

        byteStore.clear()
        #expect(byteStore.isEmpty)
        #expect(byteStore.totalBytes == 0)
    }

    @Test(
        "CaptureHistoryLayout keeps size and clamps origin when fitting; scales and centers when oversized"
    )
    func replayRectLayout() {
        let container = CGRect(x: 0, y: 0, width: 400, height: 300)
        let fit = CaptureHistoryLayout.replayRect(
            for: CGRect(x: 350, y: 20, width: 100, height: 80),
            in: container
        )
        #expect(fit == CGRect(x: 300, y: 20, width: 100, height: 80))

        let scaled = CaptureHistoryLayout.replayRect(
            for: CGRect(x: 0, y: 0, width: 800, height: 400),
            in: container
        )
        #expect(abs(scaled.width - 400) < 0.001)
        #expect(abs(scaled.height - 200) < 0.001)
        #expect(abs(scaled.midX - 200) < 0.001)
        #expect(abs(scaled.midY - 150) < 0.001)
    }

    @Test(
        "Replay supports ,/. switching and draft return, blocks expanding selection, and export keeps lastRegion clean"
    )
    func replayFlowAndLastRegionProtection() throws {
        let historyStore = CaptureHistoryStore()
        let img1 = try makeSolidImage(width: 80, height: 60, red: 200)
        let img2 = try makeSolidImage(width: 60, height: 40, red: 40)
        let screen = CGRect(x: 0, y: 0, width: 200, height: 150)
        let entry1 = CaptureHistoryEntry(
            croppedBaseImage: img1,
            localSelectionRect: CGRect(x: 20, y: 20, width: 80, height: 60),
            globalSelectionRect: CGRect(x: 20, y: 20, width: 80, height: 60),
            relativeAnnotations: [
                AnnotationItem(kind: .rectangle(rect: CGRect(x: 5, y: 5, width: 20, height: 10)))
            ]
        )
        let entry2 = CaptureHistoryEntry(
            croppedBaseImage: img2,
            localSelectionRect: CGRect(x: 50, y: 40, width: 60, height: 40),
            globalSelectionRect: CGRect(x: 50, y: 40, width: 60, height: 40)
        )
        historyStore.record(entry1)
        historyStore.record(entry2)

        let liveImage = try makeSolidImage(width: 200, height: 150, red: 10)
        let session = CaptureSession(screenFrame: screen, image: liveImage, historyStore: historyStore)
        let view = session.selectionView
        view.selectionRect = CGRect(x: 10, y: 10, width: 50, height: 50)

        // Press , to enter the newest history entry (entry2)
        view.stepHistoryBackward()
        #expect(view.isReplayingHistory)
        #expect(view.replayState?.entry.id == entry2.id)
        #expect(view.selectionRect == CGRect(x: 50, y: 40, width: 60, height: 40))

        // Forbid starting a new selection outside the cropped history image
        view.beginNewSelection(at: CGPoint(x: 5, y: 5))
        #expect(view.dragMode == nil)
        #expect(view.selectionRect == CGRect(x: 50, y: 40, width: 60, height: 40))

        // Press , again to switch to entry1, with relative annotations restored to screen coordinates
        view.stepHistoryBackward()
        #expect(view.replayState?.entry.id == entry1.id)
        #expect(view.annotations.count == 1)
        if case let .rectangle(rect) = view.annotations[0].kind {
            #expect(rect == CGRect(x: 25, y: 25, width: 20, height: 10))
        } else {
            Issue.record("Expected restored rectangle annotation")
        }

        // Replay export image size matches the entry1 cropped image
        let exported = try #require(session.croppedImage())
        #expect(exported.width == 80 && exported.height == 60)

        // Press . twice to restore the original live selection draft
        view.stepHistoryForward()
        #expect(view.replayState?.entry.id == entry2.id)
        view.stepHistoryForward()
        #expect(!view.isReplayingHistory)
        #expect(view.selectionRect == CGRect(x: 10, y: 10, width: 50, height: 50))
        #expect(view.annotations.isEmpty)
    }
}
