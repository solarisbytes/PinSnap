import CoreGraphics

@MainActor
extension SelectionView {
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
}
