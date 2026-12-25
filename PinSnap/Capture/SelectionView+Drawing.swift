import AppKit
import Carbon.HIToolbox

extension SelectionView {
    func drawHandles(in selection: CGRect) {
        let side: CGFloat = 7
        let centers = SelectionGeometry.handleCenters(for: selection)
        for handle in SelectionHandle.allCases {
            guard let center = centers[handle] else { continue }
            let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            NSColor.white.setFill()
            NSColor.darkGray.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1
            path.fill()
            path.stroke()
        }
    }

    func drawSizeLabel(for selection: CGRect) {
        let size = sizeUnit == .px ? pixelCropSize : selection.size
        let unit = sizeUnit.rawValue
        let text = "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) \(unit)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = text.size(withAttributes: attributes)
        let padding: CGFloat = 5
        let boxSize = CGSize(width: textSize.width + padding * 2, height: textSize.height + padding * 1.2)
        let box = SelectionGeometry.labelFrame(labelSize: boxSize, near: selection, in: bounds)
        NSColor(white: 0.15, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        text.draw(
            in: box.insetBy(dx: padding, dy: (box.height - textSize.height) / 2),
            withAttributes: attributes
        )
    }

    func drawHintBanner(_ text: String) {
        let str = text as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = str.size(withAttributes: attributes)
        let boxSize = CGSize(width: textSize.width + 28, height: textSize.height + 16)
        let origin = CGPoint(
            x: bounds.midX - boxSize.width / 2,
            y: bounds.maxY - boxSize.height - 80
        )
        let box = CGRect(origin: origin, size: boxSize)
        NSColor(white: 0.15, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        str.draw(in: box.insetBy(dx: 14, dy: 8), withAttributes: attributes)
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
                resizeCursor(for: handle).set()
            case let .resizeAnnotation(_, handle, _, _):
                switch handle {
                case let .rectHandle(rectHandle):
                    resizeCursor(for: rectHandle).set()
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
            return resizeCursor(for: handle)
        }
        if activeTool == .select, selection.contains(point) {
            return .openHand
        }
        return nil
    }

    private func resizeCursor(for handle: SelectionHandle) -> NSCursor {
        switch handle {
        case .top, .bottom:
            .resizeUpDown
        case .left, .right:
            .resizeLeftRight
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            cornerResizeCursor(for: handle)
        }
    }

    private func cornerResizeCursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch handle {
            case .topLeft: return .frameResize(position: .topLeft, directions: .all)
            case .topRight: return .frameResize(position: .topRight, directions: .all)
            case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
            case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
            default: return .crosshair
            }
        }
        switch handle {
        case .topLeft, .bottomRight:
            return Self.nwseResizeCursor
        case .topRight, .bottomLeft:
            return Self.neswResizeCursor
        default:
            return .crosshair
        }
    }

    private static let nwseResizeCursor: NSCursor = makeDiagonalResizeCursor(nwse: true)
    private static let neswResizeCursor: NSCursor = makeDiagonalResizeCursor(nwse: false)

    /// Diagonal resize cursor compatible with macOS 14 (macOS 15+ uses the system `frameResize` directly).
    private static func makeDiagonalResizeCursor(nwse: Bool) -> NSCursor {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: nwse ? -.pi / 4 : .pi / 4)

            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: -7.5, y: 0))
            arrow.line(to: CGPoint(x: -3.5, y: 3.5))
            arrow.line(to: CGPoint(x: -3.5, y: 1.2))
            arrow.line(to: CGPoint(x: 3.5, y: 1.2))
            arrow.line(to: CGPoint(x: 3.5, y: 3.5))
            arrow.line(to: CGPoint(x: 7.5, y: 0))
            arrow.line(to: CGPoint(x: 3.5, y: -3.5))
            arrow.line(to: CGPoint(x: 3.5, y: -1.2))
            arrow.line(to: CGPoint(x: -3.5, y: -1.2))
            arrow.line(to: CGPoint(x: -3.5, y: -3.5))
            arrow.close()

            NSColor.white.setStroke()
            arrow.lineWidth = 2.0
            arrow.stroke()
            NSColor.black.setFill()
            arrow.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 10, y: 10))
    }

    func makeAnnotationItem(
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint],
        isShiftPressed: Bool = false
    ) -> AnnotationItem? {
        AnnotationEditing.makeAnnotationItem(
            AnnotationDraftInput(
                tool: tool,
                start: start,
                end: end,
                points: points,
                isShiftPressed: isShiftPressed
            ),
            state: annotationState,
            in: interactionBounds
        )
    }

    func handleColorPickKey() {
        let point = resolvedMagnifierCursorPoint()
        let override = activeMagnifierSourceOverride()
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
            refreshMagnifier(at: point)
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
