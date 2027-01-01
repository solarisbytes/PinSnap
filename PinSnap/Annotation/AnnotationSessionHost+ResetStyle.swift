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
}
