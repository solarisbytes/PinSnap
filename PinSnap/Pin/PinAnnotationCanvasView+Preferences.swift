import AppKit

extension PinAnnotationCanvasView: AnnotationSessionHost {
    var sessionInteractionBounds: CGRect { logicalBounds }

    var sessionTextViewScale: CGFloat {
        bounds.width > 0 && logicalSize.width > 0 ? bounds.width / logicalSize.width : 1
    }

    func sessionPersistStylePreferences() {
        guard let preferencesStore else { return }
        preferencesStore.save(annotationState.merged(stylePreferences: preferencesStore.load()))
    }

    func sessionNotifyAnnotationsChanged() {
        needsDisplay = true
    }

    func sessionLayoutToolbarAfterToolChange() {
        onToolbarSizeDidChange?()
    }

    func sessionSyncToolbarSelectionState() {
        syncToolbarSelectionState()
    }

    func sessionResetStylePreferences() {
        let prefs = preferencesStore?.resetAnnotationDefaults() ?? .default
        annotationState.apply(stylePreferences: prefs)
        syncSessionToolbarFromActiveState()
        sessionApplyResetDefaultsToSelectionIfNeeded()
        onToolbarSizeDidChange?()
    }

    func sessionNewTextOrigin(at point: CGPoint, fontSize: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: max(0, point.y - fontSize / 2))
    }

    func makeSessionTextFieldFrame(
        origin: CGPoint,
        displayFontSize: CGFloat
    ) -> (view: NSView, frame: CGRect) {
        let viewOrigin = PinAnnotationGeometry.logicalToView(origin, viewSize: bounds.size, logicalSize: logicalSize)
        let fieldWidth = min(max(bounds.maxX - viewOrigin.x - 8, 90), 280)
        let fieldHeight = max(displayFontSize + 10, 26)
        let rect = CGRect(x: viewOrigin.x, y: max(0, viewOrigin.y - 4), width: fieldWidth, height: fieldHeight)
        return (self, rect)
    }

    func loadPreferences() {
        annotationState.apply(stylePreferences: preferencesStore?.load() ?? .default)
        syncSessionToolbarFromActiveState()
    }

    func control(_: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        sessionHandleTextCommand(textView: textView, commandSelector: commandSelector)
    }
}
