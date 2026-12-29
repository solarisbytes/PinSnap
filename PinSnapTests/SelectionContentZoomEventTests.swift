import AppKit
@testable import PinSnap
import Testing

@MainActor
struct SelectionContentZoomEventTests {
    @Test("Entering a second history entry with an identical replay rect still clears prior content zoom")
    func identicalHistoryReplayRectResetsZoom() throws {
        let image = try makeSolidImage(width: 80, height: 80, color: NSColor.white)
        let store = CaptureHistoryStore(maxCount: 4, maxTotalBytes: 10_000_000)
        let rect = CGRect(x: 20, y: 20, width: 60, height: 50)
        for _ in 0 ..< 2 {
            store.record(CaptureHistoryEntry(
                croppedBaseImage: image,
                localSelectionRect: rect,
                globalSelectionRect: rect
            ))
        }
        let view = SelectionView(image: image, screenSize: CGSize(width: 100, height: 100), historyStore: store)
        view.selectionRect = rect

        view.stepHistoryBackward()
        #expect(view.isReplayingHistory)
        view.contentSourceRect = CGRect(x: 30, y: 30, width: 30, height: 25)
        #expect(view.isContentZoomed)

        view.stepHistoryBackward()
        #expect(view.selectionRect == rect)
        #expect(!view.isContentZoomed)
        #expect(view.contentSourceRect == nil)
    }

    @Test("Text editor scale uses zoom only when the edited text origin lies inside the visible source rect")
    func textEditorScaleMatchesVisibleSourceMapping() throws {
        let image = try makeSolidImage(width: 100, height: 100, color: NSColor.white)
        let view = SelectionView(image: image, screenSize: CGSize(width: 100, height: 100))
        view.selectionRect = CGRect(x: 0, y: 0, width: 100, height: 100)
        view.contentSourceRect = CGRect(x: 0, y: 0, width: 50, height: 50)

        view.activeTextOrigin = CGPoint(x: 25, y: 25)
        #expect(abs(view.sessionTextViewScale - 2) < 0.001)

        let outsideOrigin = CGPoint(x: 80, y: 80)
        view.activeTextOrigin = outsideOrigin
        #expect(view.sessionTextViewScale == 1)
        #expect(view.contentDisplayPoint(forSourcePoint: outsideOrigin) == outsideOrigin)
    }

    @Test(
        "Content zoom scroll consumes inside selection, ignores outside and zero-delta events, and leaves frame fixed"
    )
    func scrollEventRoutingBoundaries() throws {
        let image = try makeSolidImage(width: 200, height: 200, color: NSColor.white)
        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 200, height: 200), image: image)
        let view = session.selectionView
        let selection = CGRect(x: 20, y: 20, width: 100, height: 100)
        view.selectionRect = selection

        let outside = try makeScrollEvent(delta: 10)
        #expect(!view.handleContentZoomScroll(with: outside, atPrimaryLocal: CGPoint(x: 5, y: 5)))
        #expect(!view.isContentZoomed)

        let zero = try makeScrollEvent(delta: 0)
        #expect(view.handleContentZoomScroll(with: zero, atPrimaryLocal: CGPoint(x: 60, y: 60)))
        #expect(!view.isContentZoomed)

        let inside = try makeScrollEvent(delta: 10)
        #expect(view.handleContentZoomScroll(with: inside, atPrimaryLocal: CGPoint(x: 60, y: 60)))
        #expect(view.isContentZoomed)
        #expect(view.selectionRect == selection)
    }

    @Test("Starting single-screen scrolling capture resets content zoom before the capture callback")
    func scrollCaptureResetsContentZoom() throws {
        let image = try makeSolidImage(width: 200, height: 200, color: NSColor.white)
        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 200, height: 200), image: image)
        let view = session.selectionView
        view.selectionRect = CGRect(x: 20, y: 20, width: 80, height: 80)
        view.contentSourceRect = CGRect(x: 30, y: 30, width: 40, height: 40)
        var callbackSawUnzoomed = false
        session.onRequestScrollCapture = { _ in callbackSawUnzoomed = !view.isContentZoomed }

        session.handleScrollCaptureTrigger()
        #expect(callbackSawUnzoomed)
        #expect(!view.isContentZoomed)
    }

    @Test("Color pick on zoomed content samples mapped source point after cursor moves")
    func colorPickUsesMappedSourcePointAfterCursorMoves() throws {
        let context = try #require(CGContext(
            data: nil,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 200))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: 40, y: 0, width: 160, height: 200))
        let image = try #require(context.makeImage())
        let view = SelectionView(
            image: image,
            screenSize: CGSize(width: 200, height: 200),
            magnifierEnabled: false
        )
        view.selectionRect = CGRect(x: 0, y: 0, width: 80, height: 80)
        view.contentSourceRect = SelectionContentZoom.zoomedSourceRect(
            selection: CGRect(x: 0, y: 0, width: 80, height: 80),
            currentSourceRect: nil,
            around: CGPoint(x: 10, y: 40),
            factor: 4,
            in: CGRect(x: 0, y: 0, width: 200, height: 200)
        )
        // Display x=60 maps back to source x=22.5 (red); raw x=60 would sample blue.
        view.lastMagnifierCursorPoint = CGPoint(x: 60, y: 40)
        var picked: String?
        view.onPickColor = { picked = $0 }

        view.handleColorPickKey()
        #expect(picked == "#FF0000")
    }

    @Test(
        "Render helpers reject non-finite or unrepresentable target pixel sizes instead of trapping in Int conversion"
    )
    func nonFiniteTargetPixelSizesReturnNil() throws {
        let image = try makeSolidImage(width: 10, height: 10, color: NSColor.white)
        #expect(RenderEngine
            .renderResized(image: image, targetPixelSize: CGSize(width: CGFloat.nan, height: 10)) == nil)
        #expect(RenderEngine.renderResized(
            image: image,
            targetPixelSize: CGSize(width: CGFloat.infinity, height: 10)
        ) == nil)
        #expect(RenderEngine.renderContentRegion(
            image: image,
            baseScreenSize: CGSize(width: 10, height: 10),
            sourceRect: CGRect(x: 0, y: 0, width: 10, height: 10),
            targetPixelSize: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 10),
            annotations: []
        ) == nil)
    }

    private func makeScrollEvent(delta: Int32) throws -> NSEvent {
        let cgEvent = try #require(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: delta,
            wheel2: 0,
            wheel3: 0
        ))
        return try #require(NSEvent(cgEvent: cgEvent))
    }

    private func makeSolidImage(width: Int, height: Int, color: NSColor) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }
}
