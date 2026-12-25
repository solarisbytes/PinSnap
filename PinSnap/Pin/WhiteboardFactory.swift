import CoreGraphics
import Foundation

enum WhiteboardBackgroundPreset: String, CaseIterable, Equatable, Sendable {
    case paperWhite = "#FFFFFF"
    case warmPaper = "#FFFBF0"
    case softGray = "#F2F3F5"
    case chalkboard = "#1F2937"

    var displayTitle: String {
        switch self {
        case .paperWhite: L10n.tr("whiteboard.bg.white", fallback: "纯白")
        case .warmPaper: L10n.tr("whiteboard.bg.warm", fallback: "米黄")
        case .softGray: L10n.tr("whiteboard.bg.gray", fallback: "浅灰")
        case .chalkboard: L10n.tr("whiteboard.bg.chalk", fallback: "黑板")
        }
    }
}

struct WhiteboardPreferences: Equatable, Sendable {
    static let minWidth = 200
    static let maxWidth = 2400
    static let minHeight = 160
    static let maxHeight = 1600
    static let defaultWidthValue = 640
    static let defaultHeightValue = 420
    static let defaultBackgroundHex = WhiteboardBackgroundPreset.paperWhite.rawValue

    var backgroundColorHex: String = WhiteboardPreferences.defaultBackgroundHex
    var defaultWidth: Int = WhiteboardPreferences.defaultWidthValue
    var defaultHeight: Int = WhiteboardPreferences.defaultHeightValue

    static let `default` = WhiteboardPreferences()

    var clampedWidth: Int {
        min(max(defaultWidth, Self.minWidth), Self.maxWidth)
    }

    var clampedHeight: Int {
        min(max(defaultHeight, Self.minHeight), Self.maxHeight)
    }

    var resolvedBackgroundColor: SRGBColor {
        ColorConversion.parseHex(backgroundColorHex)?.color ?? .white
    }

    static func normalized(
        backgroundColorHex: String?,
        width: Int?,
        height: Int?,
        fallback: WhiteboardPreferences = .default
    ) -> WhiteboardPreferences {
        let hex: String = if let rawHex = backgroundColorHex, let parsed = ColorConversion.parseHex(rawHex) {
            parsed.hex
        } else {
            ColorConversion.parseHex(fallback.backgroundColorHex)?.hex ?? defaultBackgroundHex
        }
        let resolvedW = min(max(width ?? fallback.defaultWidth, minWidth), maxWidth)
        let resolvedH = min(max(height ?? fallback.defaultHeight, minHeight), maxHeight)
        return WhiteboardPreferences(
            backgroundColorHex: hex,
            defaultWidth: resolvedW,
            defaultHeight: resolvedH
        )
    }
}

@MainActor
final class WhiteboardPreferencesStore {
    private enum Key {
        static let backgroundColorHex = "whiteboard.backgroundColorHex"
        static let defaultWidth = "whiteboard.defaultWidth"
        static let defaultHeight = "whiteboard.defaultHeight"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> WhiteboardPreferences {
        let rawHex = defaults.string(forKey: Key.backgroundColorHex)
        let rawW = defaults.object(forKey: Key.defaultWidth) != nil ? defaults.integer(forKey: Key.defaultWidth) : nil
        let rawH = defaults.object(forKey: Key.defaultHeight) != nil ? defaults.integer(forKey: Key.defaultHeight) : nil
        return WhiteboardPreferences.normalized(
            backgroundColorHex: rawHex,
            width: rawW,
            height: rawH
        )
    }

    func save(_ preferences: WhiteboardPreferences) {
        let normalized = WhiteboardPreferences.normalized(
            backgroundColorHex: preferences.backgroundColorHex,
            width: preferences.defaultWidth,
            height: preferences.defaultHeight
        )
        defaults.set(normalized.backgroundColorHex, forKey: Key.backgroundColorHex)
        defaults.set(normalized.defaultWidth, forKey: Key.defaultWidth)
        defaults.set(normalized.defaultHeight, forKey: Key.defaultHeight)
    }
}

enum WhiteboardFactory {
    static func makeBlankImage(
        size: CGSize,
        scale: CGFloat = 1.0,
        backgroundColor: SRGBColor = .white
    ) -> CGImage? {
        let safeScale = max(1.0, min(scale, 3.0))
        let width = min(
            max(Int((size.width * safeScale).rounded()), WhiteboardPreferences.minWidth),
            WhiteboardPreferences.maxWidth * 3
        )
        let height = min(
            max(Int((size.height * safeScale).rounded()), WhiteboardPreferences.minHeight),
            WhiteboardPreferences.maxHeight * 3
        )
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.setFillColor(backgroundColor.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
