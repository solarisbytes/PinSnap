import AppKit

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    convenience init(screenFrame: CGRect, contentView: NSView) {
        self.init(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        FloatingWindowSupport.applyOverlayChrome(
            to: self,
            level: .screenSaver,
            hasShadow: false,
            collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary]
        )
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        self.contentView = contentView
    }
}
