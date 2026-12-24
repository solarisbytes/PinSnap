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
        let size = pixelCropSize
        let text = "\(Int(size.width)) × \(Int(size.height)) px" as NSString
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

    func updateCursor(for point: CGPoint) {
        if !toolbarView.isHidden, toolbarView.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }
        guard let selection = selectionRect,
              let handle = SelectionGeometry.hitTestHandle(at: point, in: selection)
        else {
            if activeTool == .text {
                NSCursor.iBeam.set()
            } else {
                NSCursor.crosshair.set()
            }
            return
        }
        switch handle {
        case .top, .bottom:
            NSCursor.resizeUpDown.set()
        case .left, .right:
            NSCursor.resizeLeftRight.set()
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            cornerResizeCursor(for: handle).set()
        }
    }

    private func cornerResizeCursor(for handle: SelectionHandle) -> NSCursor {
        guard #available(macOS 15.0, *) else { return .crosshair }
        switch handle {
        case .topLeft: return .frameResize(position: .topLeft, directions: .all)
        case .topRight: return .frameResize(position: .topRight, directions: .all)
        case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
        case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
        default: return .crosshair
        }
    }

    func makeAnnotationItem(
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint]
    ) -> AnnotationItem? {
        let rect = SelectionGeometry.makeRect(from: start, to: end, in: bounds)
        let hasValidRect = rect.width >= 2 && rect.height >= 2
        let kind: AnnotationKind?

        switch tool {
        case .select, .text:
            kind = nil
        case .rectangle:
            kind = hasValidRect ? .rectangle(rect: rect) : nil
        case .ellipse:
            kind = hasValidRect ? .ellipse(rect: rect) : nil
        case .mosaic:
            kind = hasValidRect ? .mosaic(rect: rect) : nil
        case .blur:
            kind = hasValidRect ? .blur(rect: rect) : nil
        case .arrow:
            let clampedStart = SelectionGeometry.clamp(point: start, to: bounds)
            let clampedEnd = SelectionGeometry.clamp(point: end, to: bounds)
            kind = hypot(clampedEnd.x - clampedStart.x, clampedEnd.y - clampedStart.y) >= 4
                ? .arrow(start: clampedStart, end: clampedEnd)
                : nil
        case .freehand:
            let clampedPoints = points.map { SelectionGeometry.clamp(point: $0, to: bounds) }
            kind = clampedPoints.count >= 2 ? .freehand(points: clampedPoints) : nil
        }

        return kind.map { AnnotationItem(kind: $0, color: activeColor, lineWidth: activeLineWidth) }
    }

    func handleColorPickKey() {
        let point = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        if isMagnifierEnabled {
            magnifierView.update(forLocalPoint: point, in: bounds)
        }
        let scaleX = imagePixelSize.width / max(screenSize.width, 1)
        let scaleY = imagePixelSize.height / max(screenSize.height, 1)
        let pixelX = Int((point.x * scaleX).rounded(.down))
        let pixelY = Int(((screenSize.height - point.y) * scaleY).rounded(.down))
        if let color = ColorConversion.sRGBPixelColor(in: sourceImage, x: pixelX, y: pixelY) {
            onPickColor?(color.hexString)
        }
    }

    func moveSelectionWithArrow(keyCode: UInt16, isShiftPressed: Bool) {
        guard let selection = selectionRect else { return }
        let stepPixels: CGFloat = isShiftPressed ? 10 : 1
        let dxPoints = CoordinateConverter.pointDelta(
            forPixelDelta: stepPixels,
            imagePixels: imagePixelSize.width,
            screenPoints: screenSize.width
        )
        let dyPoints = CoordinateConverter.pointDelta(
            forPixelDelta: stepPixels,
            imagePixels: imagePixelSize.height,
            screenPoints: screenSize.height
        )
        let delta: CGPoint = switch Int(keyCode) {
        case kVK_LeftArrow: CGPoint(x: -dxPoints, y: 0)
        case kVK_RightArrow: CGPoint(x: dxPoints, y: 0)
        case kVK_UpArrow: CGPoint(x: 0, y: dyPoints)
        case kVK_DownArrow: CGPoint(x: 0, y: -dyPoints)
        default: .zero
        }
        guard delta != .zero else { return }
        let proposed = CGPoint(x: selection.origin.x + delta.x, y: selection.origin.y + delta.y)
        selectionRect = SelectionGeometry.move(rect: selection, proposedOrigin: proposed, in: bounds)
        layoutToolbar()
        needsDisplay = true
    }
}
