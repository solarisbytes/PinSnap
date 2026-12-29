import AppKit
@testable import PinSnap
import Testing

@MainActor
struct SelectionContentZoomTests {
    @Test("Zoom factor responds to wheel and precise trackpad deltas with bounded per-event steps")
    func zoomFactorDirectionAndBounds() {
        #expect(SelectionContentZoom.zoomFactor(scrollingDeltaY: 0, hasPreciseDeltas: false) == 1)
        #expect(SelectionContentZoom.zoomFactor(scrollingDeltaY: 2, hasPreciseDeltas: false) > 1)
        #expect(SelectionContentZoom.zoomFactor(scrollingDeltaY: -2, hasPreciseDeltas: false) < 1)
        #expect(SelectionContentZoom.zoomFactor(scrollingDeltaY: 10000, hasPreciseDeltas: true) <= exp(0.25) + 0.0001)
        #expect(SelectionContentZoom.zoomFactor(scrollingDeltaY: -10000, hasPreciseDeltas: true) >= exp(-0.25) - 0.0001)
    }

    @Test("Repeated cursor-centered zoom keeps the content point under the cursor fixed")
    func anchorStaysFixedAcrossRepeatedZoom() throws {
        let selection = CGRect(x: 20, y: 30, width: 200, height: 100)
        let cursor = CGPoint(x: 165, y: 72)
        var source: CGRect?

        for _ in 0 ..< 6 {
            let current = source ?? selection
            let sourcePoint = SelectionContentZoom.sourcePoint(
                fromDisplayPoint: cursor,
                selection: selection,
                sourceRect: current
            )
            let next = SelectionContentZoom.zoomedSourceRect(
                selection: selection,
                currentSourceRect: source,
                around: cursor,
                factor: 1.25,
                in: CGRect(x: 0, y: 0, width: 400, height: 300)
            )
            let displayedPoint = SelectionContentZoom.displayPoint(
                forSourcePoint: sourcePoint,
                selection: selection,
                sourceRect: next
            )
            #expect(abs(displayedPoint.x - cursor.x) < 0.001)
            #expect(abs(displayedPoint.y - cursor.y) < 0.001)
            #expect(next.minX >= 0 && next.maxX <= 400)
            #expect(next.minY >= 0 && next.maxY <= 300)
            source = next
        }

        let finalSource = try #require(source)
        #expect(abs(SelectionContentZoom.scale(selection: selection, sourceRect: finalSource) - pow(1.25, 6)) < 0.001)
    }

    @Test("Zoom clamps to 1x-8x, preserves aspect ratio, and stays within screen bounds")
    func zoomLimitsAndEdgeClamping() {
        let selection = CGRect(x: 0, y: 0, width: 200, height: 100)
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 200)

        let maxZoom = SelectionContentZoom.zoomedSourceRect(
            selection: selection,
            currentSourceRect: nil,
            around: CGPoint(x: 199, y: 99),
            factor: 100,
            in: bounds
        )
        #expect(abs(maxZoom.width - 25) < 0.001)
        #expect(abs(maxZoom.height - 12.5) < 0.001)
        #expect(maxZoom.minX >= bounds.minX && maxZoom.maxX <= bounds.maxX)
        #expect(maxZoom.minY >= bounds.minY && maxZoom.maxY <= bounds.maxY)

        let zoomedOut = SelectionContentZoom.zoomedSourceRect(
            selection: selection,
            currentSourceRect: maxZoom,
            around: CGPoint(x: 100, y: 50),
            factor: 0.0001,
            in: bounds
        )
        #expect(zoomedOut == selection)
    }

    @Test("Outer selection changes reset content zoom")
    func selectionChangeResetsZoom() throws {
        let image = try makeSolidImage(width: 100, height: 100, color: NSColor.white)
        let view = SelectionView(image: image, screenSize: CGSize(width: 100, height: 100))
        view.selectionRect = CGRect(x: 10, y: 10, width: 60, height: 40)
        view.contentSourceRect = CGRect(x: 20, y: 20, width: 30, height: 20)
        #expect(view.isContentZoomed)

        view.selectionRect = CGRect(x: 12, y: 12, width: 60, height: 40)
        #expect(!view.isContentZoomed)
        #expect(view.contentSourceRect == nil)
    }

    @Test("Export keeps outer frame pixel dimensions while sampling zoomed content and reset restores 1x")
    func exportUsesZoomedContentWithoutChangingOutputSize() throws {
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
        context.fill(CGRect(x: 0, y: 0, width: 50, height: 200))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: 50, y: 0, width: 150, height: 200))
        let image = try #require(context.makeImage())

        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 200, height: 200), image: image)
        let view = session.selectionView
        let selection = CGRect(x: 0, y: 0, width: 80, height: 80)
        view.selectionRect = selection
        let baseline = try #require(session.croppedImage())
        #expect(isRed(pixel: pixelColor(in: baseline, x: baseline.width / 2, y: baseline.height / 2)))

        let zoomedSource = SelectionContentZoom.zoomedSourceRect(
            selection: selection,
            currentSourceRect: nil,
            around: CGPoint(x: 65, y: 40),
            factor: 4,
            in: CGRect(x: 0, y: 0, width: 200, height: 200)
        )
        view.contentSourceRect = zoomedSource
        let zoomed = try #require(session.croppedImage())
        #expect(view.selectionRect == selection)
        #expect(zoomed.width == baseline.width && zoomed.height == baseline.height)
        #expect(isBlue(pixel: pixelColor(in: zoomed, x: zoomed.width / 2, y: zoomed.height / 2)))

        view.resetContentZoom()
        let restored = try #require(session.croppedImage())
        #expect(!view.isContentZoomed)
        #expect(isRed(pixel: pixelColor(in: restored, x: restored.width / 2, y: restored.height / 2)))
    }

    @Test("Direct content-region rendering matches 1x crop geometry and preserves annotation mapping on Retina")
    func directContentRegionRenderMatchesBaseline() throws {
        let context = try #require(CGContext(
            data: nil,
            width: 400,
            height: 300,
            bitsPerComponent: 8,
            bytesPerRow: 400 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        context.setFillColor(NSColor.green.cgColor)
        context.fill(CGRect(x: 200, y: 0, width: 200, height: 300))
        let image = try #require(context.makeImage())
        let baseSize = CGSize(width: 200, height: 150)
        let source = CGRect(x: 20, y: 30, width: 80, height: 60)
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: source,
            screenSize: baseSize,
            imagePixelSize: CGSize(width: 400, height: 300)
        )

        let rendered = try #require(RenderEngine.renderContentRegion(
            image: image,
            baseScreenSize: baseSize,
            sourceRect: source,
            targetPixelSize: pixelRect.size,
            annotations: []
        ))
        let baseline = try #require(RenderEngine.renderCrop(image: image, pixelRect: pixelRect))
        #expect(rendered.width == baseline.width && rendered.height == baseline.height)
        #expect(pixelColor(in: rendered, x: 10, y: 10) == pixelColor(in: baseline, x: 10, y: 10))
        #expect(pixelColor(in: rendered, x: 60, y: 60) == pixelColor(in: baseline, x: 60, y: 60))
    }

    @Test("Zoomed history relative annotations scale positions and line widths consistently")
    func zoomedHistoryAnnotationsScaleLineWidth() throws {
        let image = try makeSolidImage(width: 200, height: 200, color: NSColor.white)
        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 200, height: 200), image: image)
        let view = session.selectionView
        let selection = CGRect(x: 20, y: 20, width: 100, height: 100)
        view.selectionRect = selection
        let item = AnnotationItem(
            kind: .line(start: CGPoint(x: 30, y: 40), end: CGPoint(x: 70, y: 40)),
            color: .red,
            lineWidth: 4,
            opacity: 1
        )
        view.history.append(item)
        let source = CGRect(x: 30, y: 30, width: 50, height: 50)
        view.contentSourceRect = source

        let entry = try #require(session.makeHistoryEntry())
        #expect(entry.relativeAnnotations.count == 1)
        let mapped = try #require(entry.relativeAnnotations.first)
        #expect(abs(mapped.lineWidth - 8) < 0.001)
        if case let .line(start, _) = mapped.kind {
            #expect(abs(start.x - 0) < 0.001)
            #expect(abs(start.y - 20) < 0.001)
        } else {
            Issue.record("Expected line annotation")
        }
    }

    @Test("Hit tolerance in source space corresponds to a fixed display-space radius under zoom")
    func hitToleranceAccountsForContentScale() {
        let item = AnnotationItem(kind: .rectangle(rect: CGRect(x: 10, y: 10, width: 40, height: 40)))
        let farSourcePoint = CGPoint(x: 30, y: 54)
        let nearSourcePoint = CGPoint(x: 30, y: 51.2)
        #expect(AnnotationEditing.hitTest(point: farSourcePoint, in: [item], tolerance: 6 / 4) == nil)
        #expect(AnnotationEditing.hitTest(point: nearSourcePoint, in: [item], tolerance: 6 / 4) == item.id)
    }

    @Test("Text drawn through direct content-region CTM scales its rendered glyph extent with zoom")
    func zoomedTextScalesUnderContentCTM() throws {
        let image = try makeSolidImage(width: 200, height: 100, color: NSColor.white)
        let baseSize = CGSize(width: 200, height: 100)
        let text = AnnotationItem(
            kind: .text(origin: CGPoint(x: 20, y: 30), content: "W", fontSize: 24),
            color: .red
        )
        let source = CGRect(x: 10, y: 20, width: 60, height: 50)
        let oneX = try #require(RenderEngine.renderContentRegion(
            image: image,
            baseScreenSize: baseSize,
            sourceRect: source,
            targetPixelSize: CGSize(width: 60, height: 50),
            annotations: [text]
        ))
        let twoX = try #require(RenderEngine.renderContentRegion(
            image: image,
            baseScreenSize: baseSize,
            sourceRect: source,
            targetPixelSize: CGSize(width: 120, height: 100),
            annotations: [text]
        ))
        let oneWidth = try #require(coloredColumnSpan(in: oneX))
        let twoWidth = try #require(coloredColumnSpan(in: twoX))
        let ratio = Double(twoWidth) / Double(oneWidth)
        #expect(ratio > 1.7 && ratio < 2.3)
    }

    private func coloredColumnSpan(in image: CGImage) -> Int? {
        guard let data = image.dataProvider?.data as Data? else { return nil }
        let bytesPerPixel = image.bitsPerPixel / 8
        let bytesPerRow = image.bytesPerRow
        guard bytesPerPixel >= 3 else { return nil }
        var minX = Int.max
        var maxX = -1
        for row in 0 ..< image.height {
            for column in 0 ..< image.width {
                let index = row * bytesPerRow + column * bytesPerPixel
                guard index + 2 < data.count else { continue }
                if data[index] > 150, data[index + 2] < 100 {
                    minX = min(minX, column)
                    maxX = max(maxX, column)
                }
            }
        }
        return maxX >= minX ? maxX - minX + 1 : nil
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

    private func pixelColor(in image: CGImage, x column: Int, y row: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return pixel }
        context.draw(
            image,
            in: CGRect(x: -column, y: -(image.height - 1 - row), width: image.width, height: image.height)
        )
        return pixel
    }

    private func isRed(pixel: [UInt8]) -> Bool { pixel[0] > 200 && pixel[2] < 50 }
    private func isBlue(pixel: [UInt8]) -> Bool { pixel[2] > 200 && pixel[0] < 50 }
}
