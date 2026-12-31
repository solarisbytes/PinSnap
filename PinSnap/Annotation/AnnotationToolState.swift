import AppKit
import CoreGraphics

/// Tool state shared by screenshot annotation and pin re-annotation so the two editors do not diverge in style
/// handling.
struct AnnotationToolState: Equatable, Sendable {
    var tool: AnnotationTool
    var color: SRGBColor = .red
    var lineWidth: CGFloat = 4
    var fontSize: CGFloat = 18
    var opacity: CGFloat = 1.0
    var highlighterOpacity: CGFloat = 1.0
    var lineStyle: AnnotationLineStyle = .solid
    var arrowStyle: AnnotationArrowStyle = .tapered
    var shapeFilled = false
    var textBackgroundEnabled = false
    var textStrokeEnabled = false
    var magnifierShape: MagnifierShape = .circle
    var magnifierFactor: CGFloat = 2.0
    var magnifierConnectorEnabled = true

    func currentTextStyle(
        backgroundEnabled: Bool? = nil,
        strokeEnabled: Bool? = nil,
        baseColor: SRGBColor? = nil
    ) -> AnnotationTextStyle {
        AnnotationEditing.textStyle(
            backgroundEnabled: backgroundEnabled ?? textBackgroundEnabled,
            strokeEnabled: strokeEnabled ?? textStrokeEnabled,
            baseColor: baseColor ?? color
        )
    }

    mutating func apply(stylePreferences prefs: CapturePreferences) {
        color = prefs.annotationColor
        lineWidth = prefs.lineWidth
        fontSize = prefs.fontSize
        opacity = prefs.opacity
        highlighterOpacity = prefs.highlighterOpacity
        lineStyle = prefs.lineStyle
        arrowStyle = prefs.arrowStyle
        shapeFilled = prefs.shapeFilled
        textBackgroundEnabled = prefs.textBackgroundEnabled
        textStrokeEnabled = prefs.textStrokeEnabled
        magnifierShape = prefs.magnifierShape
        magnifierFactor = prefs.magnifierFactor
        magnifierConnectorEnabled = prefs.magnifierConnectorEnabled
    }

    func merged(stylePreferences prefs: CapturePreferences) -> CapturePreferences {
        var result = prefs
        result.annotationColor = color
        result.lineWidth = lineWidth
        result.fontSize = fontSize
        result.opacity = opacity
        result.highlighterOpacity = highlighterOpacity
        result.lineStyle = lineStyle
        result.arrowStyle = arrowStyle
        result.shapeFilled = shapeFilled
        result.textBackgroundEnabled = textBackgroundEnabled
        result.textStrokeEnabled = textStrokeEnabled
        result.magnifierShape = magnifierShape
        result.magnifierFactor = magnifierFactor
        result.magnifierConnectorEnabled = magnifierConnectorEnabled
        return result
    }
}

struct AnnotationDraftInput: Sendable {
    let tool: AnnotationTool
    let start: CGPoint
    let end: CGPoint
    let points: [CGPoint]
    let isShiftPressed: Bool
}

extension AnnotationEditing {
    static let magnifierMaxDimension: CGFloat = 260
    static let magnifierMinDimension: CGFloat = 60
    static let magnifierOffset: CGFloat = 16
    static let magnifierMargin: CGFloat = 8

    static func clampedOpacity(_ value: CGFloat) -> CGFloat {
        min(max(value, 0.1), 1.0)
    }

    static func textStyle(
        backgroundEnabled: Bool,
        strokeEnabled: Bool,
        baseColor: SRGBColor
    ) -> AnnotationTextStyle {
        let luminance = 0.299 * baseColor.red + 0.587 * baseColor.green + 0.114 * baseColor.blue
        let contrastColor: SRGBColor = luminance > 0.65 ? .black : .white
        let backgroundColor = backgroundEnabled
            ? SRGBColor(
                red: contrastColor.red,
                green: contrastColor.green,
                blue: contrastColor.blue,
                alpha: 0.78
            )
            : nil
        let strokeColor = strokeEnabled ? contrastColor : nil
        return AnnotationTextStyle(
            backgroundColor: backgroundColor,
            strokeColor: strokeColor,
            strokeWidth: strokeEnabled ? 2.5 : 0
        )
    }

    static func textFieldFontSize(_ fontSize: CGFloat, viewScale: CGFloat) -> CGFloat {
        max(8, fontSize * max(viewScale, 0.01))
    }

    static func makeAnnotationItem(
        _ input: AnnotationDraftInput,
        state: AnnotationToolState,
        in bounds: CGRect
    ) -> AnnotationItem? {
        guard let kind = makeAnnotationKind(input, state: state, in: bounds) else { return nil }
        let itemOpacity = input.tool == .highlighter
            ? clampedOpacity(state.highlighterOpacity)
            : (input.tool.usesOpacity ? clampedOpacity(state.opacity) : 1.0)
        return AnnotationItem(
            kind: kind,
            color: state.color,
            lineWidth: state.lineWidth,
            opacity: itemOpacity,
            lineStyle: state.lineStyle,
            arrowStyle: state.arrowStyle,
            textStyle: input.tool == .text ? state.currentTextStyle() : .none,
            isFilled: input.tool.usesFillMode && state.shapeFilled
        )
    }

    private static func makeAnnotationKind(
        _ input: AnnotationDraftInput,
        state: AnnotationToolState,
        in bounds: CGRect
    ) -> AnnotationKind? {
        let tool = input.tool
        let rect = SelectionGeometry.constrainedRect(
            from: input.start,
            to: input.end,
            in: bounds,
            lockSquare: input.isShiftPressed && tool.usesFillMode
        )
        let validRect = rect.width >= 2 && rect.height >= 2
        switch tool {
        case .select, .text, .stepCounter, .eraser:
            return nil
        case .rectangle:
            return validRect ? .rectangle(rect: rect) : nil
        case .roundedRectangle:
            return validRect
                ? .roundedRectangle(rect: rect, cornerRadius: defaultRoundedCornerRadius)
                : nil
        case .ellipse:
            return validRect ? .ellipse(rect: rect) : nil
        case .mosaic:
            return validRect ? .mosaic(rect: rect) : nil
        case .blur:
            return validRect ? .blur(rect: rect) : nil
        case .line, .arrow:
            return makeLinearAnnotationKind(
                tool: tool,
                start: input.start,
                end: input.end,
                snapAngles: input.isShiftPressed,
                in: bounds
            )
        case .freehand, .highlighter:
            let clamped = input.points.map { SelectionGeometry.clamp(point: $0, to: bounds) }
            guard clamped.count >= 2 else { return nil }
            return tool == .highlighter ? .highlighter(points: clamped) : .freehand(points: clamped)
        case .magnifier:
            return makeMagnifierKind(
                from: rect,
                factor: state.magnifierFactor,
                shape: state.magnifierShape,
                showConnector: state.magnifierConnectorEnabled,
                in: bounds
            )
        }
    }

    private static func makeLinearAnnotationKind(
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        snapAngles: Bool,
        in bounds: CGRect
    ) -> AnnotationKind? {
        let clampedStart = SelectionGeometry.clamp(point: start, to: bounds)
        let clampedEnd = SelectionGeometry.constrainedLineEnd(
            from: clampedStart,
            to: end,
            in: bounds,
            snapAngles: snapAngles
        )
        guard hypot(clampedEnd.x - clampedStart.x, clampedEnd.y - clampedStart.y) >= 4 else { return nil }
        return tool == .line
            ? .line(start: clampedStart, end: clampedEnd)
            : .arrow(start: clampedStart, end: clampedEnd)
    }

    private static func makeMagnifierKind(
        from rect: CGRect,
        factor requestedFactor: CGFloat,
        shape: MagnifierShape,
        showConnector: Bool,
        in bounds: CGRect
    ) -> AnnotationKind? {
        guard rect.width >= 10, rect.height >= 10 else { return nil }
        let clampedRequested = min(max(requestedFactor, 1.5), 4.0)
        let maxW = min(magnifierMaxDimension, bounds.width * 0.45)
        let maxH = min(magnifierMaxDimension, bounds.height * 0.45)
        let maxUniformFactor = min(maxW / rect.width, maxH / rect.height)
        let minUniformFactor = max(magnifierMinDimension / rect.width, magnifierMinDimension / rect.height)
        let effectiveFactor = max(min(clampedRequested, maxUniformFactor), min(minUniformFactor, maxUniformFactor))
        let targetWidth = rect.width * effectiveFactor
        let targetHeight = rect.height * effectiveFactor
        let candidateX = rect.maxX + magnifierOffset
        let originX = candidateX + targetWidth <= bounds.maxX - magnifierMargin
            ? candidateX
            : max(bounds.minX + magnifierMargin, rect.minX - magnifierOffset - targetWidth)
        let originY = min(
            max(rect.midY - targetHeight / 2, bounds.minY + magnifierMargin),
            max(bounds.minY + magnifierMargin, bounds.maxY - targetHeight - magnifierMargin)
        )
        return .magnifier(
            sourceRect: rect,
            targetRect: CGRect(x: originX, y: originY, width: targetWidth, height: targetHeight),
            magnification: effectiveFactor,
            shape: shape,
            showBorder: true,
            showConnector: showConnector
        )
    }

    @MainActor
    static func drawHoverOverlay(for item: AnnotationItem) {
        let rect = boundingRect(for: item)
        guard !rect.isNull else { return }
        let dash = NSBezierPath(rect: rect.insetBy(dx: -3, dy: -3))
        dash.lineWidth = 1.5
        dash.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
        dash.stroke()
    }

    @MainActor
    static func drawSelectionOverlay(for item: AnnotationItem) {
        let rect = boundingRect(for: item)
        guard !rect.isNull else { return }
        let dash = NSBezierPath(rect: rect.insetBy(dx: -3, dy: -3))
        dash.lineWidth = 1.5
        dash.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        dash.stroke()
        for entry in handles(for: item) {
            let radius: CGFloat = 4.5
            let oval = NSBezierPath(ovalIn: CGRect(
                x: entry.point.x - radius,
                y: entry.point.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            NSColor.white.setFill()
            NSColor.controlAccentColor.setStroke()
            oval.lineWidth = 1.5
            oval.fill()
            oval.stroke()
        }
    }
}
