import CoreGraphics
import Foundation

extension PinAnnotationCanvasView {
    func loadPreferences() {
        let prefs = preferencesStore?.load() ?? .default
        activeColor = prefs.annotationColor
        activeLineWidth = prefs.lineWidth
        activeFontSize = prefs.fontSize
        activeOpacity = prefs.opacity
        activeHighlighterOpacity = prefs.highlighterOpacity
        activeLineStyle = prefs.lineStyle
        activeArrowStyle = prefs.arrowStyle
        activeShapeFilled = prefs.shapeFilled
        activeTextBackgroundEnabled = prefs.textBackgroundEnabled
        activeTextStrokeEnabled = prefs.textStrokeEnabled
        activeMagnifierShape = prefs.magnifierShape
        activeMagnifierFactor = prefs.magnifierFactor
        activeMagnifierConnectorEnabled = prefs.magnifierConnectorEnabled
        syncToolbarFromActiveState()
    }

    func syncToolbarFromActiveState() {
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
        syncHistoryState()
    }

    func persistPreferences() {
        guard let preferencesStore else { return }
        var prefs = preferencesStore.load()
        prefs.annotationColor = activeColor
        prefs.lineWidth = activeLineWidth
        prefs.fontSize = activeFontSize
        prefs.opacity = activeOpacity
        prefs.highlighterOpacity = activeHighlighterOpacity
        prefs.lineStyle = activeLineStyle
        prefs.arrowStyle = activeArrowStyle
        prefs.shapeFilled = activeShapeFilled
        prefs.textBackgroundEnabled = activeTextBackgroundEnabled
        prefs.textStrokeEnabled = activeTextStrokeEnabled
        prefs.magnifierShape = activeMagnifierShape
        prefs.magnifierFactor = activeMagnifierFactor
        prefs.magnifierConnectorEnabled = activeMagnifierConnectorEnabled
        preferencesStore.save(prefs)
    }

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
}
