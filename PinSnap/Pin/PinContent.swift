import CoreGraphics
import Foundation

enum PinContent {
    case image(CGImage)
}

@MainActor
final class PinItem {
    let id = UUID()
    let content: PinContent
    let window: PinWindow

    init(content: PinContent, window: PinWindow) {
        self.content = content
        self.window = window
    }
}
