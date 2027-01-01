import AppKit

/// Shared editing-session contract implemented by both screenshot selection and pin re-annotation canvases.
@MainActor
protocol AnnotationSessionHost: NSTextFieldDelegate {
    var history: AnnotationHistory { get set }
    var annotationState: AnnotationToolState { get set }
    var selectedAnnotationID: UUID? { get set }

    var activeTextField: NSTextField? { get set }
    var activeTextOrigin: CGPoint? { get set }
    var editingAnnotationID: UUID? { get set }
    var savedTextEditColor: SRGBColor? { get set }
    var savedTextEditFontSize: CGFloat? { get set }

    var opacityScrollBaseline: [AnnotationItem]? { get set }
    var opacityScrollCommitWorkItem: DispatchWorkItem? { get set }

    var toolbarView: ToolbarView { get }
    var preferencesStore: CapturePreferencesStore? { get }

    var sessionInteractionBounds: CGRect { get }
    var sessionTextViewScale: CGFloat { get }

    func sessionPersistStylePreferences()
    func sessionNotifyAnnotationsChanged()
    func sessionLayoutToolbarAfterToolChange()
    func sessionSyncToolbarSelectionState()
    func sessionResetStylePreferences()
    func sessionShowOpacityHint(_ opacity: CGFloat)
    func makeSessionTextFieldFrame(
        origin: CGPoint,
        displayFontSize: CGFloat
    ) -> (view: NSView, frame: CGRect)
    func sessionPrepareForTextInput(at point: CGPoint)
    func sessionFocusCanvasAfterText()
    func sessionNewTextOrigin(at point: CGPoint, fontSize: CGFloat) -> CGPoint
}

extension AnnotationSessionHost {
    var activeTool: AnnotationTool {
        get { annotationState.tool }
        set { annotationState.tool = newValue }
    }

    var activeColor: SRGBColor {
        get { annotationState.color }
        set { annotationState.color = newValue }
    }

    var activeLineWidth: CGFloat {
        get { annotationState.lineWidth }
        set { annotationState.lineWidth = newValue }
    }

    var activeFontSize: CGFloat {
        get { annotationState.fontSize }
        set { annotationState.fontSize = newValue }
    }

    var activeOpacity: CGFloat {
        get { annotationState.opacity }
        set { annotationState.opacity = newValue }
    }

    var activeHighlighterOpacity: CGFloat {
        get { annotationState.highlighterOpacity }
        set { annotationState.highlighterOpacity = newValue }
    }

    var activeLineStyle: AnnotationLineStyle {
        get { annotationState.lineStyle }
        set { annotationState.lineStyle = newValue }
    }

    var activeArrowStyle: AnnotationArrowStyle {
        get { annotationState.arrowStyle }
        set { annotationState.arrowStyle = newValue }
    }

    var activeShapeFilled: Bool {
        get { annotationState.shapeFilled }
        set { annotationState.shapeFilled = newValue }
    }

    var activeTextBackgroundEnabled: Bool {
        get { annotationState.textBackgroundEnabled }
        set { annotationState.textBackgroundEnabled = newValue }
    }

    var activeTextStrokeEnabled: Bool {
        get { annotationState.textStrokeEnabled }
        set { annotationState.textStrokeEnabled = newValue }
    }

    var activeMagnifierShape: MagnifierShape {
        get { annotationState.magnifierShape }
        set { annotationState.magnifierShape = newValue }
    }

    var activeMagnifierFactor: CGFloat {
        get { annotationState.magnifierFactor }
        set { annotationState.magnifierFactor = newValue }
    }

    var activeMagnifierConnectorEnabled: Bool {
        get { annotationState.magnifierConnectorEnabled }
        set { annotationState.magnifierConnectorEnabled = newValue }
    }

    var selectedAnnotation: AnnotationItem? {
        guard let selectedAnnotationID else { return nil }
        return history.annotations.first { $0.id == selectedAnnotationID }
    }

    var isEditingText: Bool { activeTextField != nil }

    func currentTextStyle(
        backgroundEnabled: Bool? = nil,
        strokeEnabled: Bool? = nil,
        baseColor: SRGBColor? = nil
    ) -> AnnotationTextStyle {
        annotationState.currentTextStyle(
            backgroundEnabled: backgroundEnabled,
            strokeEnabled: strokeEnabled,
            baseColor: baseColor
        )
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
            in: sessionInteractionBounds
        )
    }

    func syncSessionToolbarFromActiveState() {
        toolbarView.performBatchUpdate {
            toolbarView.selectedTool = activeTool
            toolbarView.selectedColor = activeColor
            toolbarView.selectedLineWidth = activeLineWidth
            toolbarView.selectedFontSize = activeFontSize
            toolbarView.selectedOpacity = activeTool == .highlighter ? activeHighlighterOpacity : activeOpacity
            toolbarView.selectedLineStyle = activeLineStyle
            toolbarView.selectedArrowStyle = activeArrowStyle
            toolbarView.isShapeFilled = activeShapeFilled
            toolbarView.isTextBackgroundEnabled = activeTextBackgroundEnabled
            toolbarView.isTextStrokeEnabled = activeTextStrokeEnabled
            toolbarView.selectedMagnifierShape = activeMagnifierShape
            toolbarView.selectedMagnifierFactor = activeMagnifierFactor
            toolbarView.isMagnifierConnectorEnabled = activeMagnifierConnectorEnabled
            syncSessionHistoryState()
        }
    }

    func syncSessionHistoryState() {
        toolbarView.canUndo = history.canUndo
        toolbarView.canRedo = history.canRedo
    }

    func sessionApplyItemStyleToToolbar(_ item: AnnotationItem, tool: AnnotationTool) {
        toolbarView.performBatchUpdate {
            if tool.usesColor { toolbarView.selectedColor = item.color }
            if tool.usesLineWidth { toolbarView.selectedLineWidth = item.lineWidth }
            if tool.usesLineStyle { toolbarView.selectedLineStyle = item.lineStyle }
            if tool.usesArrowStyle { toolbarView.selectedArrowStyle = item.arrowStyle }
            if tool.usesFillMode { toolbarView.isShapeFilled = item.isFilled }
            if tool.usesOpacity { toolbarView.selectedOpacity = item.opacity }
            if tool.usesTextStyle {
                toolbarView.isTextBackgroundEnabled = item.textStyle.backgroundColor != nil
                toolbarView.isTextStrokeEnabled = item.textStyle.strokeWidth > 0
            }
            if case let .text(_, _, fontSize) = item.kind { toolbarView.selectedFontSize = fontSize }
            if case let .magnifier(_, _, factor, shape, _, connector) = item.kind {
                toolbarView.selectedMagnifierFactor = factor
                toolbarView.selectedMagnifierShape = shape
                toolbarView.isMagnifierConnectorEnabled = connector
            }
        }
    }
}

extension AnnotationSessionHost where Self: NSView {
    func sessionPrepareForTextInput(at _: CGPoint) {}
    func sessionNewTextOrigin(at point: CGPoint, fontSize: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: point.y - fontSize / 2)
    }

    func sessionShowOpacityHint(_: CGFloat) {}
    func sessionFocusCanvasAfterText() { window?.makeFirstResponder(self) }

    func sessionBindSharedToolbar() {
        toolbarView.onSelectTool = { [weak self] tool in
            guard let self else { return }
            commitActiveTextIfNeeded()
            activeTool = tool
            if tool != .select, selectedAnnotationID != nil { selectedAnnotationID = nil }
            toolbarView.selectedOpacity = tool == .highlighter ? activeHighlighterOpacity : activeOpacity
            sessionLayoutToolbarAfterToolChange()
        }
        sessionBindPrimaryStyleToolbar()
        sessionBindSecondaryStyleToolbar()
    }

    private func sessionBindPrimaryStyleToolbar() {
        toolbarView.onSelectColor = { [weak self] color in
            guard let self else { return }
            activeColor = color
            activeTextField?.textColor = color.nsColor
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, color: color) }
        }
        toolbarView.onSelectLineWidth = { [weak self] width in
            guard let self else { return }
            activeLineWidth = width
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, lineWidth: width) }
        }
        toolbarView.onSelectOpacity = { [weak self] opacity in
            self?.sessionApplyOpacityValue(opacity)
        }
        toolbarView.onEndOpacityAdjustment = { [weak self] in
            self?.commitPendingOpacityChangeIfNeeded()
        }
        toolbarView.onSelectFontSize = { [weak self] fontSize in
            guard let self else { return }
            activeFontSize = fontSize
            activeTextField?.font = .systemFont(
                ofSize: AnnotationEditing.textFieldFontSize(fontSize, viewScale: sessionTextViewScale),
                weight: .semibold
            )
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, fontSize: fontSize) }
        }
        toolbarView.onSelectLineStyle = { [weak self] style in
            guard let self else { return }
            activeLineStyle = style
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, lineStyle: style) }
        }
        toolbarView.onSelectArrowStyle = { [weak self] style in
            guard let self else { return }
            activeArrowStyle = style
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, arrowStyle: style) }
        }
        toolbarView.onToggleShapeFilled = { [weak self] filled in
            guard let self else { return }
            activeShapeFilled = filled
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, isFilled: filled) }
        }
    }

    private func sessionBindSecondaryStyleToolbar() {
        toolbarView.onToggleTextBackground = { [weak self] in
            self?.sessionUpdateTextStyleToggle(
                isBackground: true,
                enabled: self?.toolbarView.isTextBackgroundEnabled ?? false
            )
        }
        toolbarView.onToggleTextStroke = { [weak self] in
            self?.sessionUpdateTextStyleToggle(
                isBackground: false,
                enabled: self?.toolbarView.isTextStrokeEnabled ?? false
            )
        }
        toolbarView.onSelectMagnifierShape = { [weak self] shape in
            guard let self else { return }
            activeMagnifierShape = shape
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection {
                AnnotationEditing.updatedMagnifier($0, shape: shape, in: sessionInteractionBounds)
            }
        }
        toolbarView.onSelectMagnifierFactor = { [weak self] factor in
            guard let self else { return }
            activeMagnifierFactor = factor
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection {
                AnnotationEditing.updatedMagnifier($0, magnification: factor, in: sessionInteractionBounds)
            }
        }
        toolbarView.onToggleMagnifierConnector = { [weak self] in
            guard let self else { return }
            let show = toolbarView.isMagnifierConnectorEnabled
            activeMagnifierConnectorEnabled = show
            sessionPersistStylePreferences()
            sessionApplyStyleToSelection {
                AnnotationEditing.updatedMagnifier($0, showConnector: show, in: sessionInteractionBounds)
            }
        }
        toolbarView.onResetStyles = { [weak self] in self?.sessionResetStylePreferences() }
        toolbarView.onUndo = { [weak self] in self?.performUndo() }
        toolbarView.onRedo = { [weak self] in self?.performRedo() }
    }

    private func sessionUpdateTextStyleToggle(isBackground: Bool, enabled: Bool) {
        if isBackground { activeTextBackgroundEnabled = enabled } else { activeTextStrokeEnabled = enabled }
        sessionPersistStylePreferences()
        guard let item = selectedAnnotation, case .text = item.kind else { return }
        let bgOn = isBackground ? enabled : (item.textStyle.backgroundColor != nil)
        let strokeOn = isBackground ? (item.textStyle.strokeWidth > 0) : enabled
        let style = currentTextStyle(backgroundEnabled: bgOn, strokeEnabled: strokeOn, baseColor: item.color)
        sessionApplyStyleToSelection { AnnotationEditing.updatedStyle($0, textStyle: style) }
    }

    func sessionApplyOpacityValue(_ opacity: CGFloat) {
        let targetTool = selectedAnnotation.map { AnnotationEditing.tool(for: $0) } ?? activeTool
        guard targetTool.usesOpacity else { return }
        let clamped = AnnotationEditing.clampedOpacity(opacity)
        guard let selected = selectedAnnotation else {
            sessionSetDefaultOpacity(clamped, for: targetTool)
            return
        }
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        if opacityScrollBaseline == nil {
            opacityScrollBaseline = history.annotations
        }
        toolbarView.selectedOpacity = clamped
        history.previewReplace(
            id: selected.id,
            with: AnnotationEditing.updatedStyle(selected, opacity: clamped)
        )
        sessionShowOpacityHint(clamped)
        sessionNotifyAnnotationsChanged()
    }

    func sessionSetDefaultOpacity(_ opacity: CGFloat, for targetTool: AnnotationTool) {
        let clamped = AnnotationEditing.clampedOpacity(opacity)
        if targetTool == .highlighter {
            activeHighlighterOpacity = clamped
        } else {
            activeOpacity = clamped
        }
        toolbarView.selectedOpacity = clamped
        sessionPersistStylePreferences()
        sessionShowOpacityHint(clamped)
    }

    func sessionApplyStyleToSelection(_ transform: (AnnotationItem) -> AnnotationItem) {
        guard let item = selectedAnnotation else { return }
        if history.replace(id: item.id, with: transform(item)) {
            syncSessionHistoryState()
            sessionNotifyAnnotationsChanged()
        }
    }

    func performUndo() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, history.undo() else { return }
        if let id = selectedAnnotationID, !history.annotations.contains(where: { $0.id == id }) {
            selectedAnnotationID = nil
        }
        syncSessionHistoryState()
        sessionNotifyAnnotationsChanged()
    }

    func performRedo() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, history.redo() else { return }
        if let id = selectedAnnotationID, !history.annotations.contains(where: { $0.id == id }) {
            selectedAnnotationID = nil
        }
        syncSessionHistoryState()
        sessionNotifyAnnotationsChanged()
    }

    func commitPendingOpacityChangeIfNeeded() {
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        guard let baseline = opacityScrollBaseline else { return }
        opacityScrollBaseline = nil
        history.commitChange(previousAnnotations: baseline)
        syncSessionHistoryState()
    }

    func sessionNudgeSelectedAnnotation(keyCode: UInt16, step: CGSize) {
        guard let selected = selectedAnnotation else { return }
        let delta = AnnotationSessionLogic.arrowNudgeDelta(keyCode: keyCode, step: step)
        guard delta != .zero else { return }
        let moved = AnnotationEditing.moved(selected, by: delta, in: sessionInteractionBounds)
        guard moved != selected else { return }
        if history.replace(id: selected.id, with: moved) {
            syncSessionHistoryState()
            sessionNotifyAnnotationsChanged()
        }
    }

    func deleteSelectedAnnotation() {
        commitPendingOpacityChangeIfNeeded()
        guard activeTextField == nil, let id = selectedAnnotationID else { return }
        if history.remove(id: id) {
            selectedAnnotationID = nil
            syncSessionHistoryState()
            sessionNotifyAnnotationsChanged()
        }
    }
}
