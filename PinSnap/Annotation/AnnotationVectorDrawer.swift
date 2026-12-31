import AppKit
import CoreGraphics

enum AnnotationVectorDrawer {
    static func applyLineDash(
        _ style: AnnotationLineStyle,
        lineWidth: CGFloat,
        scale: CGFloat = 1,
        in context: CGContext
    ) {
        let unit = max(scale, 1)
        switch style {
        case .solid:
            context.setLineDash(phase: 0, lengths: [])
        case .dashed:
            context.setLineDash(phase: 0, lengths: [max(6 * unit, lineWidth * 3.0), max(4 * unit, lineWidth * 1.8)])
            context.setLineCap(.butt)
        case .dotted:
            context.setLineDash(phase: 0, lengths: [0.5 * unit, max(4 * unit, lineWidth * 2.2)])
            context.setLineCap(.round)
        }
    }

    // swiftlint:disable:next function_parameter_count
    static func drawLine(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        lineStyle: AnnotationLineStyle,
        scale: CGFloat = 1,
        in context: CGContext
    ) {
        guard hypot(end.x - start.x, end.y - start.y) >= 1 else { return }
        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        applyLineDash(lineStyle, lineWidth: lineWidth, scale: scale, in: context)
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
        context.restoreGState()
    }

    // swiftlint:disable:next function_parameter_count
    static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        lineStyle: AnnotationLineStyle,
        style: AnnotationArrowStyle,
        scale: CGFloat = 1,
        in context: CGContext
    ) {
        if style == .tapered {
            drawTaperedArrow(
                from: start,
                to: end,
                color: color,
                lineWidth: lineWidth,
                scale: scale,
                in: context
            )
            return
        }

        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return }

        let angle = atan2(dy, dx)
        let headLength = max(12 * max(scale, 1), lineWidth * 4.2)
        let headWidth = headLength * 0.65
        let doubleHeaded = style == .double
        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.65,
            y: end.y - sin(angle) * headLength * 0.65
        )
        let shaftStart = doubleHeaded && length > headLength * 2
            ? CGPoint(
                x: start.x + cos(angle) * headLength * 0.65,
                y: start.y + sin(angle) * headLength * 0.65
            )
            : start

        context.saveGState()
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        applyLineDash(lineStyle, lineWidth: lineWidth, scale: scale, in: context)
        context.move(to: shaftStart)
        context.addLine(to: length > headLength ? shaftEnd : end)
        context.strokePath()

        context.setLineDash(phase: 0, lengths: [])
        drawArrowHead(tip: end, angle: angle, headLength: headLength, headWidth: headWidth, in: context)
        if doubleHeaded {
            drawArrowHead(tip: start, angle: angle + .pi, headLength: headLength, headWidth: headWidth, in: context)
        }
        context.restoreGState()
    }

    // swiftlint:disable:next function_parameter_count
    private static func drawTaperedArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        scale: CGFloat,
        in context: CGContext
    ) {
        guard let shape = TaperedArrowGeometry.shape(
            start: start,
            end: end,
            lineWidth: lineWidth,
            scale: scale
        ) else { return }
        let angle = atan2(end.y - start.y, end.x - start.x)
        context.saveGState()
        context.setFillColor(color)
        context.move(to: shape.tailTop)
        context.addLine(to: shape.neckTop)
        context.addLine(to: shape.barbTop)
        context.addLine(to: shape.tip)
        context.addLine(to: shape.barbBottom)
        context.addLine(to: shape.neckBottom)
        context.addLine(to: shape.tailBottom)
        if shape.hasTailCap {
            context.addArc(
                center: start,
                radius: shape.tailRadius,
                startAngle: angle - .pi / 2,
                endAngle: angle + .pi / 2,
                clockwise: true
            )
        }
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }

    private static func drawArrowHead(
        tip: CGPoint,
        angle: CGFloat,
        headLength: CGFloat,
        headWidth: CGFloat,
        in context: CGContext
    ) {
        let left = CGPoint(
            x: tip.x - headLength * cos(angle) + headWidth * 0.5 * sin(angle),
            y: tip.y - headLength * sin(angle) - headWidth * 0.5 * cos(angle)
        )
        let right = CGPoint(
            x: tip.x - headLength * cos(angle) - headWidth * 0.5 * sin(angle),
            y: tip.y - headLength * sin(angle) + headWidth * 0.5 * cos(angle)
        )
        context.move(to: tip)
        context.addLine(to: left)
        context.addLine(to: right)
        context.closePath()
        context.fillPath()
    }
}

extension AnnotationVectorDrawer {
    static func drawFreehand(
        points: [CGPoint],
        color: CGColor,
        lineWidth: CGFloat,
        lineStyle: AnnotationLineStyle,
        scale: CGFloat = 1,
        in context: CGContext
    ) {
        guard let first = points.first else { return }
        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        applyLineDash(lineStyle, lineWidth: lineWidth, scale: scale, in: context)
        context.move(to: first)
        if points.count == 1 {
            context.addLine(to: first)
        } else {
            for point in points.dropFirst() {
                context.addLine(to: point)
            }
        }
        context.strokePath()
        context.restoreGState()
    }

    static func drawHighlighter(
        points: [CGPoint],
        color: CGColor,
        lineWidth: CGFloat,
        opacity: CGFloat,
        in context: CGContext
    ) {
        guard let first = points.first else { return }
        context.saveGState()
        context.setAlpha(min(max(opacity, 0.1), 1.0))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: first)
        if points.count == 1 {
            context.addLine(to: first)
        } else {
            for point in points.dropFirst() {
                context.addLine(to: point)
            }
        }
        context.strokePath()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // swiftlint:disable:next function_parameter_count
    static func drawText(
        _ text: String,
        at origin: CGPoint,
        fontSize: CGFloat,
        color: NSColor,
        textStyle: AnnotationTextStyle,
        scale: CGFloat,
        in context: CGContext
    ) {
        guard !text.isEmpty else { return }
        context.saveGState()
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color
        ]
        if let strokeColor = textStyle.strokeColor, textStyle.strokeWidth > 0 {
            attributes[.strokeColor] = strokeColor.nsColor
            attributes[.strokeWidth] = -abs(textStyle.strokeWidth)
        }
        let nsString = text as NSString
        if let backgroundColor = textStyle.backgroundColor {
            let size = nsString.size(withAttributes: attributes)
            let padX = 5 * scale
            let padY = 2.5 * scale
            let pillRect = CGRect(
                x: origin.x - padX,
                y: origin.y - padY,
                width: size.width + padX * 2,
                height: size.height + padY * 2
            )
            let radius = min(5 * scale, pillRect.height / 2)
            let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
            backgroundColor.nsColor.setFill()
            path.fill()
        }
        nsString.draw(at: origin, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    static func drawStepCounter(
        number: Int,
        center: CGPoint,
        radius: CGFloat,
        fillColor: SRGBColor,
        scale: CGFloat = 1,
        in context: CGContext
    ) {
        guard radius >= 1 else { return }
        let unit = max(scale, 1)
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setFillColor(fillColor.cgColor)
        context.fillEllipse(in: circleRect)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
        context.setLineWidth(max(1.5 * unit, radius * 0.12))
        context.strokeEllipse(in: circleRect.insetBy(dx: 0.5 * unit, dy: 0.5 * unit))

        let luminance = 0.299 * fillColor.red + 0.587 * fillColor.green + 0.114 * fillColor.blue
        let textColor = luminance > 0.65 ? NSColor.black : NSColor.white
        let fontSize = radius * 1.05
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: textColor
        ]
        let str = "\(number)" as NSString
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        let textSize = str.size(withAttributes: attributes)
        let textOrigin = CGPoint(
            x: center.x - textSize.width / 2,
            y: center.y - textSize.height / 2
        )
        str.draw(at: textOrigin, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}
