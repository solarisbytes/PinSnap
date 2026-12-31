import AppKit

extension AnnotationSessionHost where Self: NSView {
    func sessionApplyResetDefaultsToSelectionIfNeeded() {
        guard let item = selectedAnnotation else { return }
        let tool = AnnotationEditing.tool(for: item)
        let state = annotationState
        var updated = AnnotationEditing.updatedStyle(
            item,
            color: tool.usesColor ? state.color : nil,
            lineWidth: tool.usesLineWidth ? state.lineWidth : nil,
            fontSize: tool == .text ? state.fontSize : nil,
            opacity: tool.usesOpacity
                ? (tool == .highlighter ? state.highlighterOpacity : state.opacity)
                : nil,
            lineStyle: tool.usesLineStyle ? state.lineStyle : nil,
            arrowStyle: tool.usesArrowStyle ? state.arrowStyle : nil,
            textStyle: tool.usesTextStyle ? state.currentTextStyle() : nil,
            isFilled: tool.usesFillMode ? state.shapeFilled : nil
        )
        if case .magnifier = item.kind {
            updated = AnnotationEditing.updatedMagnifier(
                updated,
                magnification: state.magnifierFactor,
                shape: state.magnifierShape,
                showConnector: state.magnifierConnectorEnabled,
                in: sessionInteractionBounds
            )
        }
        sessionApplyStyleToSelection { _ in updated }
        sessionSyncToolbarSelectionState()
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
