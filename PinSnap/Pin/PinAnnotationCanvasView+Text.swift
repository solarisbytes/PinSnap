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
        let displayFontSize = AnnotationEditing.textFieldFontSize(fontSize, viewScale: viewScale)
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
        field.placeholderString = L10n.tr("selection.text.placeholder")
        field.delegate = self
        addSubview(field)
        activeTextField = field
        activeTextOrigin = origin
        window?.makeFirstResponder(field)
    }

    func updateActiveTextFieldFont(_ fontSize: CGFloat) {
        let viewScale = bounds.width > 0 && logicalSize.width > 0 ? bounds.width / logicalSize.width : 1
        activeTextField?.font = .systemFont(
            ofSize: AnnotationEditing.textFieldFontSize(fontSize, viewScale: viewScale),
            weight: .semibold
        )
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
        AnnotationEditing.makeAnnotationItem(
            AnnotationDraftInput(
                tool: tool,
                start: start,
                end: end,
                points: points,
                isShiftPressed: isShiftPressed
            ),
            state: annotationState,
            in: logicalBounds
        )
    }
}
