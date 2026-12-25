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
        let bounds = AnnotationEditing.boundingRect(for: item)
        guard !bounds.isNull else { return }
        let dashPath = NSBezierPath(rect: bounds.insetBy(dx: -3, dy: -3))
        dashPath.lineWidth = 1.5
        dashPath.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        dashPath.stroke()

        for entry in AnnotationEditing.handles(for: item) {
            let radius: CGFloat = 4.5
            let handleRect = CGRect(
                x: entry.point.x - radius,
                y: entry.point.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            let oval = NSBezierPath(ovalIn: handleRect)
            NSColor.white.setFill()
            NSColor.controlAccentColor.setStroke()
            oval.lineWidth = 1.5
            oval.fill()
            oval.stroke()
        }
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
                case .arrowStart, .arrowEnd:
                    NSCursor.crosshair.set()
                case .magnifierSource:
                    NSCursor.closedHand.set()
                }
            case .newSelection, .drawAnnotation:
                NSCursor.crosshair.set()
            }
            return
        }
        if !toolbarView.isHidden, toolbarView.frame.contains(point) {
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
        // 与 handleMouseDown 优先级一致：非 select 工具在选区内部优先绘制/输入文本。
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

    /// macOS 14 兼容的对角线双向箭头光标（macOS 15+ 直接使用系统 `frameResize`）。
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
        points: [CGPoint]
    ) -> AnnotationItem? {
        let rect = SelectionGeometry.makeRect(from: start, to: end, in: bounds)
        let hasValidRect = rect.width >= 2 && rect.height >= 2
        let kind: AnnotationKind?

        switch tool {
        case .select, .text, .stepCounter:
            kind = nil
        case .rectangle:
            kind = hasValidRect ? .rectangle(rect: rect) : nil
        case .roundedRectangle:
            kind = hasValidRect
                ? .roundedRectangle(rect: rect, cornerRadius: AnnotationEditing.defaultRoundedCornerRadius)
                : nil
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
        case .magnifier:
            kind = makeMagnifierKind(from: rect)
        }

        return kind.map {
            AnnotationItem(
                kind: $0,
                color: activeColor,
                lineWidth: activeLineWidth,
                opacity: tool.usesOpacity ? activeOpacity : 1.0,
                lineStyle: activeLineStyle,
                arrowStyle: activeArrowStyle,
                textStyle: tool == .text ? currentTextStyle() : .none
            )
        }
    }

    private func makeMagnifierKind(from rect: CGRect) -> AnnotationKind? {
        guard rect.width >= 10, rect.height >= 10 else { return nil }
        let requestedFactor = min(max(activeMagnifierFactor, 1.5), 4.0)
        let maxW = min(260, bounds.width * 0.45)
        let maxH = min(260, bounds.height * 0.45)
        let maxUniformFactor = min(maxW / rect.width, maxH / rect.height)
        let minUniformFactor = max(60 / rect.width, 60 / rect.height)
        let effectiveFactor = max(min(requestedFactor, maxUniformFactor), min(minUniformFactor, maxUniformFactor))
        let targetWidth = rect.width * effectiveFactor
        let targetHeight = rect.height * effectiveFactor
        let candidateX = rect.maxX + 16
        let originX = candidateX + targetWidth <= bounds.maxX - 8
            ? candidateX
            : max(bounds.minX + 8, rect.minX - 16 - targetWidth)
        let originY = min(max(rect.midY - targetHeight / 2, bounds.minY + 8), bounds.maxY - targetHeight - 8)
        let targetRect = CGRect(x: originX, y: originY, width: targetWidth, height: targetHeight)
        return .magnifier(
            sourceRect: rect,
            targetRect: targetRect,
            magnification: effectiveFactor,
            shape: activeMagnifierShape,
            showBorder: true,
            showConnector: activeMagnifierConnectorEnabled
        )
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
