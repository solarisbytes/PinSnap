import AppKit

final class PinWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    convenience init(image: CGImage, frame: CGRect) {
        let view = PinView(image: image)
        self.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .floating
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = view
        setFrame(frame, display: true)
    }
}

@MainActor
final class PinView: NSView {
    private let image: NSImage

    init(image: CGImage) {
        self.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
    }
}
