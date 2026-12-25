import CoreGraphics
import Foundation

enum PinContent {
    case image(CGImage)
    case color(hex: String, color: SRGBColor)
    case text(String)
}

@MainActor
final class PinItem {
    let id = UUID()
    let content: PinContent
    let window: PinWindow

    /// 原始基准尺寸（未缩放、未旋转）。
    let baseSize: CGSize
    var scale: CGFloat = 1.0
    var opacity: CGFloat = 1.0
    var orientation: PinOrientation = .identity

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

    init(content: PinContent, window: PinWindow, baseSize: CGSize) {
        self.content = content
        self.window = window
        self.baseSize = baseSize
    }
}
