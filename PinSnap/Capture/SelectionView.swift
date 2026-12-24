import AppKit
import Carbon.HIToolbox

@MainActor
final class SelectionView: NSView {
    private enum DragMode {
        case newSelection(start: CGPoint)
        case move(startMouse: CGPoint, originalRect: CGRect)
        case resize(handle: SelectionHandle, originalRect: CGRect)
    }

    let backgroundImage: NSImage
    let imagePixelSize: CGSize
    let screenSize: CGSize

    var selectionRect: CGRect?
    private var dragMode: DragMode?
    private var hintText: String?
    private var hintGeneration = 0

    var onCancel: (() -> Void)?
    var onConfirmCopy: (() -> Void)?
    var onPinSelection: (() -> Void)?

    init(image: CGImage, screenSize: CGSize) {
        imagePixelSize = CGSize(width: image.width, height: image.height)
        self.screenSize = screenSize
        backgroundImage = NSImage(cgImage: image, size: screenSize)
        super.init(frame: CGRect(origin: .zero, size: screenSize))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    var pixelCropSize: CGSize {
        guard let selectionRect else { return .zero }
        let crop = CoordinateConverter.pixelCropRect(
            forLocalAppKit: selectionRect,
            screenSize: screenSize,
            imagePixelSize: imagePixelSize
        )
        return crop.size
    }

    var hasValidSelection: Bool {
        guard selectionRect != nil else { return false }
        let size = pixelCropSize
        return size.width >= 2 && size.height >= 2
    }

    func showHint(_ text: String) {
        hintGeneration += 1
        let currentGeneration = hintGeneration
        hintText = text
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, hintGeneration == currentGeneration else { return }
            hintText = nil
            needsDisplay = true
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }

        backgroundImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)

        if let selection = selectionRect, selection.width > 0, selection.height > 0 {
            let maskPath = NSBezierPath()
            maskPath.appendRect(bounds)
            maskPath.appendRect(selection)
            maskPath.windingRule = .evenOdd
            NSColor(white: 0, alpha: 0.45).setFill()
            maskPath.fill()

            let border = NSBezierPath(rect: selection)
            border.lineWidth = 1
            NSColor.white.setStroke()
            border.stroke()

            drawHandles(in: selection)
            drawSizeLabel(for: selection)
        } else {
            let mask = NSBezierPath(rect: bounds)
            NSColor(white: 0, alpha: 0.45).setFill()
            mask.fill()
        }

        if let hintText {
            drawHintBanner(hintText)
        }
    }

    private func drawHandles(in selection: CGRect) {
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

    private func drawSizeLabel(for selection: CGRect) {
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

    private func drawHintBanner(_ text: String) {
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

    // MARK: - Mouse events

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        handleMouseDown(at: point, clickCount: event.clickCount)
    }

    func handleMouseDown(at point: CGPoint, clickCount: Int = 1) {
        guard let current = selectionRect else {
            beginNewSelection(at: point)
            return
        }
        // 手柄命中优先于 rect.contains，避免点击外半边或 maxX/maxY 边缘时清空选区。
        if let handle = SelectionGeometry.hitTestHandle(at: point, in: current) {
            dragMode = .resize(handle: handle, originalRect: current)
            needsDisplay = true
        } else if current.contains(point) {
            if clickCount >= 2 {
                dragMode = nil
                onConfirmCopy?()
                return
            }
            dragMode = .move(startMouse: point, originalRect: current)
            needsDisplay = true
        } else {
            beginNewSelection(at: point)
        }
    }

    private func beginNewSelection(at point: CGPoint) {
        dragMode = .newSelection(start: point)
        selectionRect = .zero
        updateCursor(for: point)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mode = dragMode else { return }
        let point = convert(event.locationInWindow, from: nil)
        switch mode {
        case let .newSelection(start):
            selectionRect = SelectionGeometry.makeRect(from: start, to: point, in: bounds)
        case let .move(startMouse, originalRect):
            let proposed = CGPoint(
                x: originalRect.origin.x + (point.x - startMouse.x),
                y: originalRect.origin.y + (point.y - startMouse.y)
            )
            selectionRect = SelectionGeometry.move(rect: originalRect, proposedOrigin: proposed, in: bounds)
        case let .resize(handle, originalRect):
            let minPointSize = CGSize(
                width: CoordinateConverter.pointDelta(
                    forPixelDelta: 2,
                    imagePixels: imagePixelSize.width,
                    screenPoints: screenSize.width
                ),
                height: CoordinateConverter.pointDelta(
                    forPixelDelta: 2,
                    imagePixels: imagePixelSize.height,
                    screenPoints: screenSize.height
                )
            )
            selectionRect = SelectionGeometry.resize(
                rect: originalRect,
                handle: handle,
                to: point,
                in: bounds,
                minSize: minPointSize
            )
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if !hasValidSelection {
            selectionRect = nil
        }
        dragMode = nil
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(for: point)
        needsDisplay = true
    }

    override func rightMouseDown(with _: NSEvent) {
        onCancel?()
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(for: convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(for point: CGPoint) {
        guard let selection = selectionRect,
              let handle = SelectionGeometry.hitTestHandle(at: point, in: selection)
        else {
            NSCursor.crosshair.set()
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

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape:
            onCancel?()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            onConfirmCopy?()
        case kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow:
            moveSelectionWithArrow(keyCode: event.keyCode, isShiftPressed: event.modifierFlags.contains(.shift))
        default:
            super.keyDown(with: event)
        }
    }

    private func moveSelectionWithArrow(keyCode: UInt16, isShiftPressed: Bool) {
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
        var delta = CGPoint.zero
        switch Int(keyCode) {
        case kVK_LeftArrow: delta = CGPoint(x: -dxPoints, y: 0)
        case kVK_RightArrow: delta = CGPoint(x: dxPoints, y: 0)
        case kVK_UpArrow: delta = CGPoint(x: 0, y: dyPoints)
        case kVK_DownArrow: delta = CGPoint(x: 0, y: -dyPoints)
        default: return
        }
        let proposed = CGPoint(x: selection.origin.x + delta.x, y: selection.origin.y + delta.y)
        selectionRect = SelectionGeometry.move(rect: selection, proposedOrigin: proposed, in: bounds)
        needsDisplay = true
    }
}
