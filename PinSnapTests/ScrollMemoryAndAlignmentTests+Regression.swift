import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

extension ScrollMemoryAndAlignmentTests {
    @Test("Stale tentative strip is discarded when returning to reference or scrolling upward before Done")
    func staleTentativeDiscardedOnReturnAndUpward() throws {
        let width = 200
        let height = 300
        // Deterministic pseudo-random texture; +80 luma noise on 20% of columns forces an ambiguous match.
        var doc = [UInt8](repeating: 0, count: width * 1200 * 4)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for row in 0 ..< 1200 {
            for col in 0 ..< width {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let idx = (row * width + col) * 4
                let value = UInt8(truncatingIfNeeded: seed >> 33)
                doc[idx] = value
                doc[idx + 1] = value
                doc[idx + 2] = value
                doc[idx + 3] = 255
            }
        }
        func frame(start: Int, noisy: Bool) -> CGImage? {
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for row in 0 ..< height {
                for col in 0 ..< width {
                    let dst = (row * width + col) * 4
                    let src = ((start + row) * width + col) * 4
                    let value: UInt8 = if noisy, col % 5 == 0 { doc[src] &+ 80 } else { doc[src] }
                    pixels[dst] = value
                    pixels[dst + 1] = value
                    pixels[dst + 2] = value
                    pixels[dst + 3] = 255
                }
            }
            return makeScrollImage(from: pixels, width: width, height: height)
        }

        let refFrame = try unwrapScrollRequired(frame(start: 100, noisy: false))
        let ambFrame = try unwrapScrollRequired(frame(start: 160, noisy: true))
        let backFrame = try unwrapScrollRequired(frame(start: 100, noisy: false))
        let upFrame = try unwrapScrollRequired(frame(start: 20, noisy: false))

        // Return to exact committed reference -> Done must export only the original viewport.
        var returnHarness = ScrollPipelineHarness()
        #expect(returnHarness.append(refFrame) == .initialized(height: height))
        #expect(returnHarness.append(ambFrame) == .unchanged)
        #expect(returnHarness.append(backFrame) == .unchanged)
        let exportedAfterReturn = try unwrapScrollRequired(returnHarness.doneAndRender())
        #expect(exportedAfterReturn.height == height)

        // Scroll upward away from the ambiguous position -> Done must not flush the stale tentative strip.
        var upHarness = ScrollPipelineHarness()
        #expect(upHarness.append(refFrame) == .initialized(height: height))
        #expect(upHarness.append(ambFrame) == .unchanged)
        #expect(upHarness.append(upFrame) != .appended(deltaHeight: 60, totalHeight: height + 60))
        #expect(upHarness.height == height)
        let exportedAfterUp = try unwrapScrollRequired(upHarness.doneAndRender())
        #expect(exportedAfterUp.height == height)
    }

    @Test("COW allocation failure on sealed canvas aborts writes and preserves exported image bytes")
    func cowAllocationFailurePreservesSealedImage() throws {
        let width = 120
        let height = 120
        let colorSpace = try unwrapScrollRequired(CGColorSpace(name: CGColorSpace.sRGB))
        var canvas = try unwrapScrollRequired(ScrollCanvas(
            width: width,
            viewportHeight: height,
            colorSpace: colorSpace,
            limits: .default
        ))
        let doc = makeScrollDocumentPixels(width: width, height: 600)
        let f0 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 0, frameHeight: height
        ))
        let f1 = try unwrapScrollRequired(makeScrollFrameImage(
            docPixels: doc, docWidth: width, startY: 50, frameHeight: height
        ))
        var initialized = false
        withBGRAFrameView(from: f0) { view in
            initialized = canvas.initializeFirstFrame(view: view, rightEdge: nil)
        }
        #expect(initialized)
        let sealed = try unwrapScrollRequired(canvas.makeUnstyledImage())
        let sealedBytes = readRGBABytes(of: sealed)
        let originalHeight = canvas.totalHeight

        canvas.mmapFactory = { _ in nil }
        var status: ScrollStitchStatus = .unchanged
        withBGRAFrameView(from: f1) { view in
            status = canvas.appendDownward(view: view, shift: 50, rightEdge: nil)
        }
        #expect(status == .allocationFailed)
        #expect(canvas.totalHeight == originalHeight)
        #expect(canvas.buffer.isSealed)
        #expect(readRGBABytes(of: sealed) == sealedBytes)
        let reExported = try unwrapScrollRequired(canvas.makeUnstyledImage())
        #expect(readRGBABytes(of: reExported) == sealedBytes)
    }
}
