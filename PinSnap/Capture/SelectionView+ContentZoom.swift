import AppKit
import CoreGraphics

/// Pure geometry for zooming captured content inside a fixed outer selection frame.
/// `sourceRect` is the region of original screen coordinates sampled into `selectionRect`.
enum SelectionContentZoom {
    static let minScale: CGFloat = 1
    static let maxScale: CGFloat = 8

    static func scale(selection: CGRect, sourceRect: CGRect) -> CGFloat {
        guard selection.width > 0, sourceRect.width > 0 else { return 1 }
        return selection.width / sourceRect.width
    }

    static func zoomFactor(scrollingDeltaY: CGFloat, hasPreciseDeltas: Bool) -> CGFloat {
        guard scrollingDeltaY.isFinite, abs(scrollingDeltaY) > 0.0001 else { return 1 }
        let sensitivity = hasPreciseDeltas ? 0.008 : 0.06
        let exponent = min(max(scrollingDeltaY * sensitivity, -0.25), 0.25)
        return exp(exponent)
    }

    static func zoomedSourceRect(
        selection: CGRect,
        currentSourceRect: CGRect?,
        around point: CGPoint,
        factor: CGFloat,
        in bounds: CGRect
    ) -> CGRect {
        guard selection.width > 0, selection.height > 0, factor.isFinite, factor > 0 else {
            return selection
        }
        let current = currentSourceRect ?? selection
        let minimumWidth = selection.width / maxScale
        let maximumWidth = selection.width / minScale
        let newWidth = min(max(current.width / factor, minimumWidth), maximumWidth)
        let newHeight = newWidth * (selection.height / selection.width)
        guard newWidth < selection.width - 0.0001 else { return selection }

        let unitX = min(max((point.x - selection.minX) / selection.width, 0), 1)
        let unitY = min(max((point.y - selection.minY) / selection.height, 0), 1)
        let focusedX = current.minX + unitX * current.width
        let focusedY = current.minY + unitY * current.height
        let originX = clampedOrigin(
            focusedX - unitX * newWidth,
            extent: newWidth,
            lower: bounds.minX,
            upper: bounds.maxX
        )
        let originY = clampedOrigin(
            focusedY - unitY * newHeight,
            extent: newHeight,
            lower: bounds.minY,
            upper: bounds.maxY
        )
        return CGRect(x: originX, y: originY, width: newWidth, height: newHeight)
    }

    static func sourcePoint(fromDisplayPoint point: CGPoint, selection: CGRect, sourceRect: CGRect) -> CGPoint {
        guard selection.width > 0, selection.height > 0 else { return point }
        let scaleX = sourceRect.width / selection.width
        let scaleY = sourceRect.height / selection.height
        return CGPoint(
            x: sourceRect.minX + (point.x - selection.minX) * scaleX,
            y: sourceRect.minY + (point.y - selection.minY) * scaleY
        )
    }

    static func displayPoint(forSourcePoint point: CGPoint, selection: CGRect, sourceRect: CGRect) -> CGPoint {
        guard sourceRect.width > 0, sourceRect.height > 0 else { return point }
        let scaleX = selection.width / sourceRect.width
        let scaleY = selection.height / sourceRect.height
        return CGPoint(
            x: selection.minX + (point.x - sourceRect.minX) * scaleX,
            y: selection.minY + (point.y - sourceRect.minY) * scaleY
        )
    }

    private static func clampedOrigin(_ value: CGFloat, extent: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        let maxOrigin = max(lower, upper - extent)
        return min(max(value, lower), maxOrigin)
    }
}

struct ContentPatchCache {
    let sourceRect: CGRect
    let targetPixelSize: CGSize
    let replayIndex: Int?
    let annotations: [AnnotationItem]
    let image: NSImage
}

extension SelectionView {
    var effectiveContentSourceRect: CGRect {
        guard let selection = selectionRect else { return .zero }
        guard let source = contentSourceRect,
              source.width > 0, source.height > 0,
              source.width <= selection.width + 0.01,
              abs(source.width * selection.height - source.height * selection.width)
              < max(0.01, selection.width * 0.001)
        else {
            return selection
        }
        let bounds = interactionBounds
        let width = min(source.width, bounds.width)
        let height = min(source.height, bounds.height)
        let originX = min(max(source.minX, bounds.minX), max(bounds.minX, bounds.maxX - width))
        let originY = min(max(source.minY, bounds.minY), max(bounds.minY, bounds.maxY - height))
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    var isContentZoomed: Bool {
        guard let selection = selectionRect, selection.width > 0 else { return false }
        return SelectionContentZoom.scale(selection: selection, sourceRect: effectiveContentSourceRect)
            > 1.0001
    }

    var contentScaleFactor: CGFloat {
        guard let selection = selectionRect else { return 1 }
        return SelectionContentZoom.scale(selection: selection, sourceRect: effectiveContentSourceRect)
    }

    func resetContentZoom() {
        guard contentSourceRect != nil || contentPatchCache != nil else { return }
        contentSourceRect = nil
        contentPatchCache = nil
        needsDisplay = true
        onSceneNeedsSync?()
    }

    func contentSourcePoint(fromDisplayPoint point: CGPoint) -> CGPoint {
        guard isContentZoomed, let selection = selectionRect else { return point }
        return SelectionContentZoom.sourcePoint(
            fromDisplayPoint: point,
            selection: selection,
            sourceRect: effectiveContentSourceRect
        )
    }

    /// Maps a pointer inside the fixed selection frame to source content coordinates; outside points stay in view
    /// space.
    func contentSourcePointForInteraction(atDisplayPoint point: CGPoint) -> CGPoint {
        guard selectionRect?.contains(point) == true else { return point }
        return contentSourcePoint(fromDisplayPoint: point)
    }

    func contentScaleFactor(atSourcePoint point: CGPoint) -> CGFloat {
        guard isContentZoomed, effectiveContentSourceRect.contains(point) else { return 1 }
        return contentScaleFactor
    }

    func contentDisplayPoint(forSourcePoint point: CGPoint) -> CGPoint {
        guard isContentZoomed, let selection = selectionRect, effectiveContentSourceRect.contains(point) else {
            return point
        }
        return SelectionContentZoom.displayPoint(
            forSourcePoint: point,
            selection: selection,
            sourceRect: effectiveContentSourceRect
        )
    }

    func contentDisplayAnnotation(_ item: AnnotationItem) -> AnnotationItem {
        guard isContentZoomed, let selection = selectionRect else { return item }
        return scaledContentAnnotation(item, targetOrigin: selection.origin)
    }

    func contentSelectionRelativeAnnotations() -> [AnnotationItem] {
        annotations.map { scaledContentAnnotation($0, targetOrigin: .zero) }
    }

    private func scaledContentAnnotation(_ item: AnnotationItem, targetOrigin: CGPoint) -> AnnotationItem {
        let scale = contentScaleFactor
        let source = effectiveContentSourceRect
        let mapped = AnnotationEditing.scaledAndTranslated(
            item,
            scaleX: scale,
            scaleY: scale,
            offset: CGPoint(
                x: targetOrigin.x - scale * source.minX,
                y: targetOrigin.y - scale * source.minY
            )
        )
        return AnnotationEditing.updatedStyle(mapped, lineWidth: item.lineWidth * scale)
    }

    func handleContentZoomScroll(with event: NSEvent, atPrimaryLocal explicitPoint: CGPoint? = nil) -> Bool {
        guard let selection = selectionRect, hasValidSelection,
              dragMode == nil, activeTextField == nil, !isInlineBarActive
        else { return false }
        let point = explicitPoint ?? unifiedPoint(from: event)
        guard selection.contains(point), !isPointOverToolbar(point) else { return false }
        guard event.momentumPhase.isEmpty else { return true }

        let delta = event.scrollingDeltaY
        guard delta.isFinite, abs(delta) > 0.0001 else { return true }
        let factor = SelectionContentZoom.zoomFactor(
            scrollingDeltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas
        )
        let nextSource = SelectionContentZoom.zoomedSourceRect(
            selection: selection,
            currentSourceRect: isContentZoomed ? effectiveContentSourceRect : nil,
            around: point,
            factor: factor,
            in: interactionBounds
        )
        let isIdentity = nextSource.width >= selection.width - 0.0001
        let normalizedNext = isIdentity ? selection : nextSource
        if normalizedNext != effectiveContentSourceRect {
            contentSourceRect = isIdentity ? nil : normalizedNext
            contentPatchCache = nil
        }
        let percent = Int((contentScaleFactor * 100).rounded())
        showHint(L10n.format("selection.hint.contentZoom", percent), duration: 0.9)
        notifySceneSync()
        return true
    }

    func contentPatchImage() -> NSImage? {
        guard let selection = selectionRect else { return nil }
        let items = currentPreviewAnnotations()
        let source = effectiveContentSourceRect
        let replayIndex = replayState?.index
        let targetPixelSize = pixelCropSize
        if let cached = contentPatchCache, isMatchingPatchCache(
            cached,
            source: source,
            targetPixelSize: targetPixelSize,
            replayIndex: replayIndex,
            annotations: items
        ) {
            return cached.image
        }
        guard let cgImage = renderContentImage(
            source: source,
            targetPixelSize: targetPixelSize,
            annotations: items,
            exportStyle: .none
        ) else { return nil }
        let image = NSImage(cgImage: cgImage, size: selection.size)
        contentPatchCache = ContentPatchCache(
            sourceRect: source,
            targetPixelSize: targetPixelSize,
            replayIndex: replayIndex,
            annotations: items,
            image: image
        )
        return image
    }

    func renderContentCroppedImage() -> CGImage? {
        guard let selection = selectionRect else { return nil }
        return renderContentImage(
            source: effectiveContentSourceRect,
            targetPixelSize: pixelCropSize,
            annotations: annotations,
            exportStyle: activeExportStyle,
            pointScale: coordinateContext.pixelScale(for: selection).width
        )
    }

    func renderContentBaseImage() -> CGImage? {
        guard selectionRect != nil else { return nil }
        return renderContentImage(
            source: effectiveContentSourceRect,
            targetPixelSize: pixelCropSize,
            annotations: [],
            exportStyle: .none
        )
    }

    private func isMatchingPatchCache(
        _ cached: ContentPatchCache,
        source: CGRect,
        targetPixelSize: CGSize,
        replayIndex: Int?,
        annotations: [AnnotationItem]
    ) -> Bool {
        cached.sourceRect == source
            && cached.targetPixelSize == targetPixelSize
            && cached.replayIndex == replayIndex
            && cached.annotations == annotations
    }

    private func renderContentImage(
        source: CGRect,
        targetPixelSize: CGSize,
        annotations: [AnnotationItem],
        exportStyle: ExportStyle,
        pointScale: CGFloat = 1
    ) -> CGImage? {
        if let replay = replayState {
            let delta = CGPoint(x: -replay.baseRect.minX, y: -replay.baseRect.minY)
            return RenderEngine.renderContentRegion(
                image: replay.entry.croppedBaseImage,
                baseScreenSize: replay.baseRect.size,
                sourceRect: source.offsetBy(dx: delta.x, dy: delta.y),
                targetPixelSize: targetPixelSize,
                annotations: annotations.map { AnnotationEditing.translated($0, by: delta) },
                exportStyle: exportStyle,
                pointScale: pointScale
            )
        }
        if let layout = multiScreenLayout {
            let context = coordinateContext
            guard let patch = MultiScreenStitcher.render(
                selectionGlobalRect: context.globalRect(fromPrimaryLocal: source),
                layout: layout,
                annotationsInPrimaryLocal: annotations,
                exportStyle: .none
            ) else { return nil }
            return RenderEngine.renderResized(
                image: patch,
                targetPixelSize: targetPixelSize,
                exportStyle: exportStyle,
                pointScale: pointScale
            )
        }
        return RenderEngine.renderContentRegion(
            image: sourceImage,
            baseScreenSize: screenSize,
            sourceRect: source,
            targetPixelSize: targetPixelSize,
            annotations: annotations,
            exportStyle: exportStyle,
            pointScale: pointScale
        )
    }
}
