import AppKit

@MainActor
enum ScreenLocator {
    static func screenAtMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

@MainActor
enum FloatingWindowSupport {
    static let overlayCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle
    ]

    static func applyOverlayChrome(
        to window: NSWindow,
        level: NSWindow.Level = .floating,
        hasShadow: Bool = true,
        ignoresMouseEvents: Bool = false,
        collectionBehavior: NSWindow.CollectionBehavior = overlayCollectionBehavior
    ) {
        window.level = level
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = hasShadow
        window.ignoresMouseEvents = ignoresMouseEvents
        window.collectionBehavior = collectionBehavior
    }

    static func configureTransparentBorderlessPanel(
        _ panel: NSPanel,
        contentView: NSView? = nil,
        level: NSWindow.Level = .floating,
        hasShadow: Bool = true,
        collectionBehavior: NSWindow.CollectionBehavior = overlayCollectionBehavior
    ) {
        applyOverlayChrome(to: panel, level: level, hasShadow: hasShadow, collectionBehavior: collectionBehavior)
        panel.acceptsMouseMovedEvents = true
        if let contentView {
            panel.contentView = contentView
        }
    }
}
