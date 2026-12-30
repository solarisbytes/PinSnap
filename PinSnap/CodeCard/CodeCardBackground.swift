import CoreGraphics
import Foundation

enum CodeCardBackgroundStyle: Equatable, Sendable {
    static let defaultSolidHex = "#1F1F24"

    case solid(hex: String)
    case transparent

    var isTransparent: Bool {
        if case .transparent = self { return true }
        return false
    }

    var normalizedSolidHex: String {
        if case let .solid(hex) = self, let parsed = ColorConversion.parseHex(hex) {
            return parsed.hex
        }
        return Self.defaultSolidHex
    }
}
