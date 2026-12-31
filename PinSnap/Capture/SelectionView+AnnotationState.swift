import AppKit
import CoreGraphics

extension SelectionView: AnnotationSessionHost {
    var sessionInteractionBounds: CGRect { interactionBounds }

    var sessionTextViewScale: CGFloat {
        let baseScale: CGFloat = bounds.width > 0 && screenSize.width > 0 ? bounds.width / screenSize.width : 1
        let zoomScale = activeTextOrigin.map { contentScaleFactor(atSourcePoint: $0) } ?? 1
        return baseScale * zoomScale
    }

    func sessionPersistStylePreferences() {
        persistCurrentPreferences()
    }

    func sessionNotifyAnnotationsChanged() {
        notifySceneSync()
    }

    func sessionLayoutToolbarAfterToolChange() {
        layoutToolbar()
        needsDisplay = true
    }

    func sessionSyncToolbarSelectionState() {
        syncToolbarSelectionState()
    }

    func sessionResetStylePreferences() {
        resetStylePreferences()
    }

    func sessionShowOpacityHint(_ opacity: CGFloat) {
        showHint(L10n.format("selection.hint.opacity", Int((opacity * 100).rounded())), duration: 0.9)
    }

    func sessionPrepareForTextInput(at point: CGPoint) {
        magnifierView.isHidden = true
        _ = onMultiScreenMagnifierSync?(point)
    }

    func sessionFocusCanvasAfterText() {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
    }

    func makeSessionTextFieldFrame(
        origin: CGPoint,
        displayFontSize: CGFloat
    ) -> (view: NSView, frame: CGRect) {
        let displayOrigin = contentDisplayPoint(forSourcePoint: origin)
        let host = overlayHost(forPrimaryLocalPoint: displayOrigin)
        let hostOrigin = CGPoint(
            x: displayOrigin.x - host.originInPrimaryLocal.x,
            y: displayOrigin.y - host.originInPrimaryLocal.y
        )
        let fieldWidth = min(max(host.bounds.maxX - hostOrigin.x - 16, 120), 320)
        let fieldHeight = max(displayFontSize + 12, 28)
        let rect = CGRect(x: hostOrigin.x, y: hostOrigin.y - 4, width: fieldWidth, height: fieldHeight)
        return (host.view, rect)
    }
}
