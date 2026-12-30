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
        if let dragMode {
            switch dragMode {
            case .move, .moveAnnotation:
                NSCursor.closedHand.set()
            case let .resize(handle, _):
                OverlayDrawing.resizeCursor(for: handle).set()
            case let .resizeAnnotation(_, handle, _, _):
                switch handle {
                case let .rectHandle(rectHandle):
                    OverlayDrawing.resizeCursor(for: rectHandle).set()
                case .lineStart, .lineEnd, .arrowStart, .arrowEnd:
                    NSCursor.crosshair.set()
                case .magnifierSource:
                    NSCursor.closedHand.set()
                }
            case .newSelection, .drawAnnotation, .eraseAnnotations:
                NSCursor.crosshair.set()
            }
            return
        }
        if isPointOverToolbar(point) {
            NSCursor.arrow.set()
            return
        }
        if let selection = selectionRect, let selectionCursor = cursor(for: selection, at: point) {
            selectionCursor.set()
            return
        }
        (activeTool == .text ? NSCursor.iBeam : NSCursor.crosshair).set()
    }

    private func cursor(for selection: CGRect, at point: CGPoint) -> NSCursor? {
        // Matches handleMouseDown priority: non-select tools draw or enter text inside the selection first.
        if activeTool != .select, selection.contains(point) {
            return activeTool == .text ? .iBeam : .crosshair
        }
        if let handle = SelectionGeometry.hitTestHandle(at: point, in: selection) {
            return OverlayDrawing.resizeCursor(for: handle)
        }
        if activeTool == .select, selection.contains(point) {
            return .openHand
        }
        return nil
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
        let stepPixels: CGFloat = isShiftPressed ? 10 : 1
        let step = singlePixelStep(multiplier: stepPixels)
        let delta: CGPoint = switch Int(keyCode) {
        case kVK_LeftArrow: CGPoint(x: -step.width, y: 0)
        case kVK_RightArrow: CGPoint(x: step.width, y: 0)
        case kVK_UpArrow: CGPoint(x: 0, y: step.height)
        case kVK_DownArrow: CGPoint(x: 0, y: -step.height)
        default: .zero
        }
        guard delta != .zero else { return }
        let proposed = CGPoint(x: selection.origin.x + delta.x, y: selection.origin.y + delta.y)
        selectionRect = SelectionGeometry.move(rect: selection, proposedOrigin: proposed, in: interactionBounds)
        layoutToolbar()
        needsDisplay = true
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
