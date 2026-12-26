import CoreGraphics
import Foundation

enum PinContent {
    case image(CGImage)
    case color(hex: String, color: SRGBColor)
    case richText(PinRichTextPayload)
    case text(String)

    var estimatedByteCount: Int {
        switch self {
        case let .image(image):
            max(0, image.bytesPerRow) * max(0, image.height)
        case let .richText(payload):
            payload.plainText.utf8.count * 2
        case let .text(text):
            text.utf8.count * 2
        case .color:
            256
        }
    }
}

struct ClosedPinSnapshot {
    let content: PinContent
    let frame: CGRect
    let baseSize: CGSize
    let scale: CGFloat
    let opacity: CGFloat
    let isMouseTransparent: Bool
    let orientation: PinOrientation
    let hasBakedShadow: Bool
    let hasBakedCornerRadius: Bool
    let isShadowEnabled: Bool
    let cornerRadius: CGFloat
    let isThumbnailMode: Bool
    let savedPreThumbnailFrame: CGRect?
    let savedPreThumbnailScale: CGFloat?
    let whiteboardBackgroundColor: SRGBColor?

    var estimatedByteCount: Int {
        content.estimatedByteCount
    }
}

@MainActor
final class PinItem {
    let id = UUID()
    var content: PinContent
    let window: PinWindow

    /// Original base size (unscaled, unrotated).
    var baseSize: CGSize
    var scale: CGFloat = 1.0
    var opacity: CGFloat = 1.0
    var orientation: PinOrientation = .identity
    var hasBakedShadow: Bool
    var hasBakedCornerRadius: Bool
    var isShadowEnabled: Bool
    var cornerRadius: CGFloat
    var isThumbnailMode = false
    var savedPreThumbnailFrame: CGRect?
    var savedPreThumbnailScale: CGFloat?
    var whiteboardBackgroundColor: SRGBColor?

    var isWhiteboard: Bool { whiteboardBackgroundColor != nil }

    var rotationQuarterTurns: Int {
        get { orientation.quarterTurns }
        set { orientation.quarterTurns = PinGeometry.normalizedQuarterTurns(newValue) }
    }

    var isFlippedHorizontal: Bool { orientation.isFlippedHorizontal }
    var isFlippedVertical: Bool { orientation.isFlippedVertical }

    var isMouseTransparent: Bool {
        get { window.ignoresMouseEvents }
        set { window.ignoresMouseEvents = newValue }
    }

    init(
        content: PinContent,
        window: PinWindow,
        baseSize: CGSize,
        hasBakedShadow: Bool = false,
        hasBakedCornerRadius: Bool = false,
        isShadowEnabled: Bool = true,
        cornerRadius: CGFloat = PinGeometry.defaultCornerRadius
    ) {
        self.content = content
        self.window = window
        self.baseSize = baseSize
        self.hasBakedShadow = hasBakedShadow
        self.hasBakedCornerRadius = hasBakedCornerRadius
        self.isShadowEnabled = isShadowEnabled
        self.cornerRadius = PinGeometry.clampedCornerRadius(cornerRadius)
    }
}
