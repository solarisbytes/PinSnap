import AppKit

extension PinAnnotationCanvasView {
    func beginTextInput(at logicalPoint: CGPoint, editing item: AnnotationItem? = nil) {
        removeActiveTextField()
        let fontSize: CGFloat
        let color: SRGBColor
        let origin: CGPoint
        let initialText: String
        if let item, case let .text(existingOrigin, content, existingSize) = item.kind {
            editingAnnotationID = item.id
            savedTextEditColor = activeColor
            savedTextEditFontSize = activeFontSize
            activeFontSize = existingSize
            activeColor = item.color
            fontSize = existingSize
            color = item.color
            origin = existingOrigin
            initialText = content
        } else {
            fontSize = activeFontSize
            color = activeColor
            origin = CGPoint(x: logicalPoint.x, y: max(0, logicalPoint.y - activeFontSize / 2))
            initialText = ""
        }
        let viewOrigin = PinAnnotationGeometry.logicalToView(origin, viewSize: bounds.size, logicalSize: logicalSize)
        let fieldWidth = min(max(bounds.maxX - viewOrigin.x - 8, 90), 280)
        let viewScale = bounds.width > 0 && logicalSize.width > 0 ? bounds.width / logicalSize.width : 1
        let displayFontSize = max(8, fontSize * viewScale)
        let fieldHeight = max(displayFontSize + 10, 26)
        let field = NSTextField(frame: CGRect(
            x: viewOrigin.x,
            y: max(0, viewOrigin.y - 4),
            width: fieldWidth,
            height: fieldHeight
        ))
        field.font = .systemFont(ofSize: displayFontSize, weight: .semibold)
        field.textColor = color.nsColor
        field.backgroundColor = NSColor(white: 0.1, alpha: 0.72)
        field.isBordered = true
        field.focusRingType = .none
        field.stringValue = initialText
        field.placeholderString = "输入文字，Enter 提交"
        field.delegate = self
        addSubview(field)
        activeTextField = field
        activeTextOrigin = origin
        window?.makeFirstResponder(field)
    }

    func updateActiveTextFieldFont(_ fontSize: CGFloat) {
        let viewScale = bounds.width > 0 && logicalSize.width > 0 ? bounds.width / logicalSize.width : 1
        activeTextField?.font = .systemFont(ofSize: max(8, fontSize * viewScale), weight: .semibold)
    }

    func commitActiveTextIfNeeded() {
        guard let field = activeTextField, let origin = activeTextOrigin else { return }
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
        }
        let raw = field.currentEditor()?.string ?? field.stringValue
        field.validateEditing()
        window?.makeFirstResponder(self)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let editID = editingAnnotationID
        let savedColor = savedTextEditColor
        let savedSize = savedTextEditFontSize
        removeActiveTextField()
        if let editID, let existing = history.annotations.first(where: { $0.id == editID }) {
            if let savedColor { activeColor = savedColor }
            if let savedSize { activeFontSize = savedSize }
            if trimmed.isEmpty {
                history.remove(id: editID)
                selectedAnnotationID = nil
            } else {
                history.replace(id: editID, with: AnnotationEditing.updatedText(existing, content: trimmed))
            }
            syncHistoryState()
        } else if !trimmed.isEmpty {
            history.append(AnnotationItem(
                kind: .text(origin: origin, content: trimmed, fontSize: activeFontSize),
                color: activeColor,
                lineWidth: activeLineWidth,
                opacity: activeOpacity,
                textStyle: currentTextStyle()
            ))
            syncHistoryState()
        }
        needsDisplay = true
    }

    func cancelActiveText() {
        if let savedColor = savedTextEditColor { activeColor = savedColor }
        if let savedSize = savedTextEditFontSize { activeFontSize = savedSize }
        removeActiveTextField()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func control(_: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelActiveText()
            return true
        }
        return false
    }

    func makeAnnotationItem(
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint],
        isShiftPressed: Bool
    ) -> AnnotationItem? {
        guard let kind = buildKind(tool: tool, start: start, end: end, points: points, isShiftPressed: isShiftPressed)
        else { return nil }
        let itemOpacity = tool == .highlighter ? activeHighlighterOpacity : (tool.usesOpacity ? activeOpacity : 1.0)
        return AnnotationItem(
            kind: kind,
            color: activeColor,
            lineWidth: activeLineWidth,
            opacity: itemOpacity,
            lineStyle: activeLineStyle,
            arrowStyle: activeArrowStyle,
            textStyle: tool == .text ? currentTextStyle() : .none,
            isFilled: tool.usesFillMode && activeShapeFilled
        )
    }

    private func buildKind(
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint],
        isShiftPressed: Bool
    ) -> AnnotationKind? {
        let rect = SelectionGeometry.constrainedRect(
            from: start,
            to: end,
            in: logicalBounds,
            lockSquare: isShiftPressed && tool.usesFillMode
        )
        if let rectKind = buildRectKind(tool: tool, rect: rect) { return rectKind }
        switch tool {
        case .line, .arrow:
            return buildLinearKind(tool: tool, start: start, end: end, snapAngles: isShiftPressed)
        case .freehand, .highlighter:
            let clamped = points.map { SelectionGeometry.clamp(point: $0, to: logicalBounds) }
            guard clamped.count >= 2 else { return nil }
            return tool == .highlighter ? .highlighter(points: clamped) : .freehand(points: clamped)
        case .magnifier: return makeMagnifierKind(from: rect)
        default: return nil
        }
    }

    private func buildRectKind(tool: AnnotationTool, rect: CGRect) -> AnnotationKind? {
        guard rect.width >= 2, rect.height >= 2 else { return nil }
        return switch tool {
        case .rectangle: .rectangle(rect: rect)
        case .roundedRectangle: .roundedRectangle(
                rect: rect,
                cornerRadius: AnnotationEditing.defaultRoundedCornerRadius
            )
        case .ellipse: .ellipse(rect: rect)
        case .mosaic: .mosaic(rect: rect)
        case .blur: .blur(rect: rect)
        default: nil
        }
    }

    private func buildLinearKind(
        tool: AnnotationTool,
        start: CGPoint,
        end: CGPoint,
        snapAngles: Bool
    ) -> AnnotationKind? {
        let clampedStart = SelectionGeometry.clamp(point: start, to: logicalBounds)
        let clampedEnd = SelectionGeometry.constrainedLineEnd(
            from: clampedStart,
            to: end,
            in: logicalBounds,
            snapAngles: snapAngles
        )
        guard hypot(clampedEnd.x - clampedStart.x, clampedEnd.y - clampedStart.y) >= 4 else { return nil }
        return tool == .line
            ? .line(start: clampedStart, end: clampedEnd)
            : .arrow(start: clampedStart, end: clampedEnd)
    }

    private func makeMagnifierKind(from rect: CGRect) -> AnnotationKind? {
        guard rect.width >= 10, rect.height >= 10 else { return nil }
        let requestedFactor = min(max(activeMagnifierFactor, 1.5), 4.0)
        let maxW = min(220, logicalSize.width * 0.48)
        let maxH = min(220, logicalSize.height * 0.48)
        let maxUniformFactor = min(maxW / rect.width, maxH / rect.height)
        let minUniformFactor = max(48 / rect.width, 48 / rect.height)
        let factor = max(min(requestedFactor, maxUniformFactor), min(minUniformFactor, maxUniformFactor))
        let targetW = rect.width * factor
        let targetH = rect.height * factor
        let originX = rect.maxX + 12 + targetW <= logicalSize.width - 4
            ? rect.maxX + 12
            : max(4, rect.minX - 12 - targetW)
        let originY = min(max(rect.midY - targetH / 2, 4), max(4, logicalSize.height - targetH - 4))
        return .magnifier(
            sourceRect: rect,
            targetRect: CGRect(x: originX, y: originY, width: targetW, height: targetH),
            magnification: factor,
            shape: activeMagnifierShape,
            showBorder: true,
            showConnector: activeMagnifierConnectorEnabled
        )
    }
}
