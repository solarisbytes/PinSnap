import AppKit

/// 独立浮动贴图二次标注工具栏面板（可吸附在极小尺寸贴图外侧并钳制在可见屏内）。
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
