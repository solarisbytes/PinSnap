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
        let bgOn = backgroundEnabled ?? activeTextBackgroundEnabled
        let strokeOn = strokeEnabled ?? activeTextStrokeEnabled
        let color = baseColor ?? activeColor
        let luminance = 0.299 * color.red + 0.587 * color.green + 0.114 * color.blue
        let contrast: SRGBColor = luminance > 0.65 ? .black : .white
        return AnnotationTextStyle(
            backgroundColor: bgOn ? SRGBColor(
                red: contrast.red,
                green: contrast.green,
                blue: contrast.blue,
                alpha: 0.78
            ) : nil,
            strokeColor: strokeOn ? contrast : nil,
            strokeWidth: strokeOn ? 2.5 : 0
        )
    }
}
