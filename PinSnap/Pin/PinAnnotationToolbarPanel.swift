import AppKit

/// Standalone floating pin re-annotation toolbar panel (can attach outside very small pins and is clamped within the
/// visible screen).
@MainActor
final class PinAnnotationToolbarPanel: NSPanel {
    let toolbarView: ToolbarView

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(toolbarView: ToolbarView = ToolbarView(frame: .zero, mode: .pinAnnotation)) {
        self.toolbarView = toolbarView
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        contentView = toolbarView
    }

    func reposition(aroundPinFrame pinFrame: CGRect, in visibleFrame: CGRect) {
        toolbarView.layoutSubtreeIfNeeded()
        let size = toolbarView.fittingSize
        let frame = PinAnnotationGeometry.toolbarPanelFrame(
            toolbarSize: size,
            aroundPinFrame: pinFrame,
            visibleFrame: visibleFrame
        )
        setFrame(frame, display: true)
    }
}
