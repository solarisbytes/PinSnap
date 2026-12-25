import CoreGraphics
import Foundation

struct DisplayCaptureTile: Sendable {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat
    let image: CGImage

    var pixelScaleX: CGFloat {
        frame.width > 0 ? CGFloat(image.width) / frame.width : max(scale, 1)
    }

    var pixelScaleY: CGFloat {
        frame.height > 0 ? CGFloat(image.height) / frame.height : max(scale, 1)
    }
}

/// Cross-screen coordination coordinate system and per-display layout (all global rectangles use AppKit coordinates).
struct MultiScreenLayout: Sendable {
    let tiles: [DisplayCaptureTile]
    let primaryDisplayID: CGDirectDisplayID
    let primaryFrame: CGRect
    let unionFrame: CGRect

    var virtualBoundsInPrimarySpace: CGRect {
        unionFrame.offsetBy(dx: -primaryFrame.minX, dy: -primaryFrame.minY)
    }

    init?(tiles: [DisplayCaptureTile], primaryDisplayID: CGDirectDisplayID) {
        guard !tiles.isEmpty else { return nil }
        let primaryTile = tiles.first { $0.displayID == primaryDisplayID } ?? tiles[0]
        self.tiles = tiles
        self.primaryDisplayID = primaryTile.displayID
        primaryFrame = primaryTile.frame
        unionFrame = tiles.reduce(primaryTile.frame) { $0.union($1.frame) }
    }

    func globalRect(fromPrimaryLocal rect: CGRect) -> CGRect {
        CoordinateConverter.globalAppKitRect(fromLocal: rect, screenFrame: primaryFrame)
    }

    func primaryLocalRect(fromGlobal rect: CGRect) -> CGRect {
        CoordinateConverter.localAppKitRect(fromGlobal: rect, screenFrame: primaryFrame)
    }

    func intersectingTiles(forGlobalRect globalRect: CGRect) -> [DisplayCaptureTile] {
        let std = globalRect.standardized
        return tiles.filter { tile in
            let hit = std.intersection(tile.frame)
            return !hit.isNull && hit.width > 0 && hit.height > 0
        }
    }

    func tile(containingGlobalPoint point: CGPoint) -> DisplayCaptureTile? {
        tiles.first { $0.frame.contains(point) }
    }

    func singleContainingTile(forGlobalRect globalRect: CGRect) -> DisplayCaptureTile? {
        let hits = intersectingTiles(forGlobalRect: globalRect)
        guard hits.count == 1 else { return nil }
        let tile = hits[0]
        return tile.frame.insetBy(dx: -0.5, dy: -0.5).contains(globalRect.standardized) ? tile : nil
    }

    func pixelDimensions(forGlobalRect globalRect: CGRect) -> CGSize {
        let std = globalRect.standardized
        guard std.width > 0, std.height > 0 else { return .zero }
        let hits = intersectingTiles(forGlobalRect: std)
        guard !hits.isEmpty else { return .zero }
        if hits.count == 1 {
            let tile = hits[0]
            let local = CoordinateConverter.localAppKitRect(fromGlobal: std, screenFrame: tile.frame)
            return CoordinateConverter.pixelCropRect(
                forLocalAppKit: local,
                screenSize: tile.frame.size,
                imagePixelSize: CGSize(width: tile.image.width, height: tile.image.height)
            ).size
        }
        let scale = MultiScreenStitcher.effectiveOutputScale(for: std, intersectingTiles: hits)
        return CGSize(
            width: max(1, (std.width * scale).rounded()),
            height: max(1, (std.height * scale).rounded())
        )
    }
}

/// Cross-screen selection cropping and mixed-DPI stitcher (single-screen selections pass through `RenderEngine.render`;
/// cross-screen compositions stay within budget).
enum MultiScreenStitcher {
    static let maxOutputPixelCount = 40_000_000

    static func effectiveOutputScale(
        for globalRect: CGRect,
        intersectingTiles tiles: [DisplayCaptureTile],
        maxPixelCount: Int = maxOutputPixelCount
    ) -> CGFloat {
        let std = globalRect.standardized
        guard std.width > 0, std.height > 0 else { return 1 }
        let rawMaxScale = tiles.map { max($0.pixelScaleX, $0.pixelScaleY) }.max() ?? 1
        let targetScale = max(1, rawMaxScale)
        let rawWidth = std.width * targetScale
        let rawHeight = std.height * targetScale
        let totalPixels = rawWidth * rawHeight
        guard totalPixels > CGFloat(maxPixelCount), totalPixels > 0 else {
            return targetScale
        }
        let shrink = sqrt(CGFloat(maxPixelCount) / totalPixels)
        return max(0.25, targetScale * shrink)
    }

    static func render(
        selectionGlobalRect: CGRect,
        layout: MultiScreenLayout,
        annotationsInPrimaryLocal: [AnnotationItem],
        exportStyle: ExportStyle = .none,
        maxPixelCount: Int = maxOutputPixelCount
    ) -> CGImage? {
        let std = selectionGlobalRect.standardized
        guard std.width > 0, std.height > 0 else { return nil }
        let hits = layout.intersectingTiles(forGlobalRect: std)
        guard !hits.isEmpty else { return nil }

        // Single-screen fast path: zero resampling and full preservation of the display's native pixel resolution.
        if hits.count == 1 {
            return renderSingleTile(
                hits[0],
                selectionGlobalRect: std,
                primaryFrame: layout.primaryFrame,
                annotationsInPrimaryLocal: annotationsInPrimaryLocal,
                exportStyle: exportStyle
            )
        }

        let scale = effectiveOutputScale(for: std, intersectingTiles: hits, maxPixelCount: maxPixelCount)
        let outWidth = max(1, Int((std.width * scale).rounded()))
        let outHeight = max(1, Int((std.height * scale).rounded()))
        guard let context = makeRGBContext(width: outWidth, height: outHeight) else { return nil }

        for tile in hits {
            drawTileSlice(tile, selectionGlobalRect: std, outputScale: scale, in: context)
        }
        guard let stitchedBase = context.makeImage() else { return nil }

        let finalImage: CGImage = if annotationsInPrimaryLocal.isEmpty {
            stitchedBase
        } else {
            drawAnnotations(
                annotationsInPrimaryLocal,
                on: stitchedBase,
                selectionGlobalRect: std,
                primaryFrame: layout.primaryFrame
            ) ?? stitchedBase
        }
        guard !exportStyle.isDefault else { return finalImage }
        return RenderEngine.applyExportStyle(to: finalImage, style: exportStyle, scale: max(1, scale))
    }

    private static func renderSingleTile(
        _ tile: DisplayCaptureTile,
        selectionGlobalRect: CGRect,
        primaryFrame: CGRect,
        annotationsInPrimaryLocal: [AnnotationItem],
        exportStyle: ExportStyle
    ) -> CGImage? {
        let localRect = CoordinateConverter.localAppKitRect(fromGlobal: selectionGlobalRect, screenFrame: tile.frame)
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localRect,
            screenSize: tile.frame.size,
            imagePixelSize: CGSize(width: tile.image.width, height: tile.image.height)
        )
        let shift = CGPoint(x: primaryFrame.minX - tile.frame.minX, y: primaryFrame.minY - tile.frame.minY)
        let shiftedAnnotations = shift == .zero
            ? annotationsInPrimaryLocal
            : annotationsInPrimaryLocal.map { AnnotationEditing.translated($0, by: shift) }
        return RenderEngine.render(
            image: tile.image,
            pixelRect: pixelRect,
            screenSize: tile.frame.size,
            annotations: shiftedAnnotations,
            exportStyle: exportStyle
        )
    }

    private static func drawTileSlice(
        _ tile: DisplayCaptureTile,
        selectionGlobalRect: CGRect,
        outputScale: CGFloat,
        in context: CGContext
    ) {
        let overlap = selectionGlobalRect.intersection(tile.frame)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return }
        let localOverlap = CoordinateConverter.localAppKitRect(fromGlobal: overlap, screenFrame: tile.frame)
        let pixelCrop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localOverlap,
            screenSize: tile.frame.size,
            imagePixelSize: CGSize(width: tile.image.width, height: tile.image.height)
        )
        guard let subImage = RenderEngine.renderCrop(image: tile.image, pixelRect: pixelCrop) else { return }
        let destRect = CGRect(
            x: (overlap.minX - selectionGlobalRect.minX) * outputScale,
            y: (overlap.minY - selectionGlobalRect.minY) * outputScale,
            width: overlap.width * outputScale,
            height: overlap.height * outputScale
        )
        context.saveGState()
        context.interpolationQuality = .high
        context.draw(subImage, in: destRect)
        context.restoreGState()
    }

    private static func drawAnnotations(
        _ annotationsInPrimaryLocal: [AnnotationItem],
        on baseImage: CGImage,
        selectionGlobalRect: CGRect,
        primaryFrame: CGRect
    ) -> CGImage? {
        let shift = CGPoint(
            x: primaryFrame.minX - selectionGlobalRect.minX,
            y: primaryFrame.minY - selectionGlobalRect.minY
        )
        let shifted = annotationsInPrimaryLocal.map { AnnotationEditing.translated($0, by: shift) }
        let fullPixelRect = CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height)
        return RenderEngine.render(
            image: baseImage,
            pixelRect: fullPixelRect,
            screenSize: selectionGlobalRect.size,
            annotations: shifted,
            exportStyle: .none
        )
    }

    private static func makeRGBContext(width: Int, height: Int) -> CGContext? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )
    }
}
