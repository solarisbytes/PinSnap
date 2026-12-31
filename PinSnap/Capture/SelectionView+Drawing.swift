import AppKit
import Carbon.HIToolbox

extension SelectionView {
    func drawHandles(in selection: CGRect) {
        OverlayDrawing.drawHandles(in: selection, fill: .white, stroke: .darkGray)
    }

    func drawSizeLabel(for selection: CGRect) {
        let size = sizeUnit == .px ? pixelCropSize : selection.size
        let unit = sizeUnit.rawValue
        let text = "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) \(unit)"
        OverlayDrawing.drawSizeLabel(text: text, near: selection, in: bounds)
    }

    func drawHintBanner(_ text: String) {
        OverlayDrawing.drawHintBanner(text: text, in: bounds)
    }

    func drawAnnotationSelection(for item: AnnotationItem) {
        AnnotationEditing.drawSelectionOverlay(for: item)
    }

    func updateCursor(for point: CGPoint) {
        let overToolbar = isPointOverToolbar(point)
        if dragMode == nil, overToolbar { return }
        resolvedCursorKind(for: point, isOverToolbar: overToolbar).nsCursor.set()
    }

    func resolvedCursorKind(for point: CGPoint, isOverToolbar: Bool) -> CanvasCursorKind {
        let annotationPoint = contentSourcePointForInteraction(atDisplayPoint: point)
        return CanvasCursorResolver.resolve(CanvasCursorContext(
            activeTool: activeTool,
            point: point,
            annotationPoint: annotationPoint,
            selection: selectionRect,
            selectedAnnotation: selectedAnnotation,
            isOverToolbar: isOverToolbar,
            annotationHitTolerance: 6 / contentScaleFactor,
            annotationHandleHitRadius: 7 / contentScaleFactor,
            drag: cursorDragState
        ))
    }

    private var cursorDragState: CanvasCursorDragState {
        guard let dragMode else { return .none }
        switch dragMode {
        case .newSelection:
            return .newSelection
        case .move:
            return .movingSelection
        case let .resize(handle, _):
            return .resizingSelection(handle)
        case .drawAnnotation:
            return .drawing
        case .eraseAnnotations:
            return .erasing
        case .moveAnnotation:
            return .movingAnnotation
        case let .resizeAnnotation(_, handle, _, _):
            return .resizingAnnotation(handle)
        }
    }

    func handleColorPickKey() {
        let displayPoint = resolvedMagnifierCursorPoint()
        let point = contentSourcePointForInteraction(atDisplayPoint: displayPoint)
        let override = activeMagnifierSourceOverride(for: point)
        let targetImage = override?.image ?? sourceImage
        let targetRect = override?.originRect ?? CGRect(origin: .zero, size: screenSize)
        let relativeCursor = CGPoint(x: point.x - targetRect.minX, y: point.y - targetRect.minY)
        let sample = MagnifierSampling.resolveSample(
            cursorLocalPoint: relativeCursor,
            offsetX: magnifierPixelOffsetX,
            offsetY: magnifierPixelOffsetY,
            screenSize: targetRect.size,
            imagePixelSize: CGSize(width: targetImage.width, height: targetImage.height)
        )
        magnifierPixelOffsetX = sample.effectiveOffsetX
        magnifierPixelOffsetY = sample.effectiveOffsetY
        if isMagnifierEnabled {
            refreshMagnifier(at: displayPoint)
        }
        if let color = ColorConversion.sRGBPixelColor(in: targetImage, x: sample.pixelX, y: sample.pixelY) {
            onPickColor?(color.formatted(as: activeColorFormat))
        }
    }

    func moveSelectionWithArrow(keyCode: UInt16, isShiftPressed: Bool) {
        guard let selection = selectionRect else { return }
        let step = singlePixelStep(multiplier: isShiftPressed ? 10 : 1)
        let delta = AnnotationSessionLogic.arrowNudgeDelta(keyCode: keyCode, step: step)
        guard delta != .zero else { return }
        let proposed = CGPoint(x: selection.origin.x + delta.x, y: selection.origin.y + delta.y)
        selectionRect = SelectionGeometry.move(rect: selection, proposedOrigin: proposed, in: interactionBounds)
        layoutToolbar()
        needsDisplay = true
    }

    func nudgeSelectedAnnotation(keyCode: UInt16, isShiftPressed: Bool) {
        let step = singlePixelStep(multiplier: isShiftPressed ? 10 : 1)
        sessionNudgeSelectedAnnotation(keyCode: keyCode, step: step)
    }

    func adjustSelectionEdge(keyCode: UInt16, shrink: Bool) {
        guard let selection = selectionRect else { return }
        let direction: SelectionEdgeDirection? = switch Int(keyCode) {
        case kVK_LeftArrow: .left
        case kVK_RightArrow: .right
        case kVK_UpArrow: .up
        case kVK_DownArrow: .down
        default: nil
        }
        guard let direction else { return }
        selectionRect = SelectionGeometry.adjustEdge(
            rect: selection,
            direction: direction,
            shrink: shrink,
            step: singlePixelStep(multiplier: 1),
            in: interactionBounds,
            minSize: minSelectionPointSize()
        )
        layoutToolbar()
        needsDisplay = true
    }

    private func singlePixelStep(multiplier: CGFloat) -> CGSize {
        coordinateContext.pointDelta(
            forPixelDelta: multiplier,
            selection: selectionRect,
            selectionIsValid: hasValidSelection
        )
    }
}
