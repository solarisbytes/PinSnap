import CoreGraphics
import Foundation

/// Color-picker, annotation style, and unit preferences remembered across capture sessions.
struct CapturePreferences: Equatable, Sendable {
    var colorFormat: ColorFormat = .hexUpper
    var annotationColor: SRGBColor = .red
    var lineWidth: CGFloat = 4
    var fontSize: CGFloat = 18
    var opacity: CGFloat = 1.0
    var highlighterOpacity: CGFloat = 1.0
    var lineStyle: AnnotationLineStyle = .solid
    var arrowStyle: AnnotationArrowStyle = .tapered
    var shapeFilled: Bool = false
    var textBackgroundEnabled: Bool = false
    var textStrokeEnabled: Bool = false
    var magnifierShape: MagnifierShape = .circle
    var magnifierFactor: CGFloat = 2.0
    var magnifierConnectorEnabled: Bool = true
    var exportStyleEnabled: Bool = false
    var sizeUnit: SizeDisplayUnit = .px
    var hdrCaptureEnabled: Bool = false

    static let `default` = CapturePreferences()
}

/// Isolates persistence of capture color format, annotation style, and unit preferences (allowing unit tests to inject
/// separate UserDefaults).
@MainActor
final class CapturePreferencesStore {
    private enum Key {
        static let colorFormat = "capture.colorFormat"
        static let annotationColorHex = "annotation.defaultColorHex"
        static let lineWidth = "annotation.defaultLineWidth"
        static let fontSize = "annotation.defaultFontSize"
        static let opacity = "annotation.defaultOpacity"
        static let highlighterOpacity = "annotation.defaultHighlighterOpacity"
        static let lineStyle = "annotation.defaultLineStyle"
        static let arrowStyle = "annotation.defaultArrowStyle"
        static let shapeFilled = "annotation.defaultShapeFilled"
        static let textBackgroundEnabled = "annotation.defaultTextBackgroundEnabled"
        static let textStrokeEnabled = "annotation.defaultTextStrokeEnabled"
        static let magnifierShape = "annotation.defaultMagnifierShape"
        static let magnifierFactor = "annotation.defaultMagnifierFactor"
        static let magnifierConnectorEnabled = "annotation.defaultMagnifierConnectorEnabled"
        static let exportStyleEnabled = "annotation.defaultExportStyleEnabled"
        static let sizeUnit = "capture.defaultSizeUnit"
        static let hdrCaptureEnabled = "capture.hdrCaptureEnabled"

        static let allKeys: [String] = [
            colorFormat,
            annotationColorHex,
            lineWidth,
            fontSize,
            opacity,
            highlighterOpacity,
            lineStyle,
            arrowStyle,
            shapeFilled,
            textBackgroundEnabled,
            textStrokeEnabled,
            magnifierShape,
            magnifierFactor,
            magnifierConnectorEnabled,
            exportStyleEnabled,
            sizeUnit,
            hdrCaptureEnabled
        ]
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> CapturePreferences {
        var prefs = CapturePreferences.default
        if let raw = defaults.string(forKey: Key.colorFormat), let parsed = ColorFormat(rawValue: raw) {
            prefs.colorFormat = parsed
        }
        if let hex = defaults.string(forKey: Key.annotationColorHex), let parsed = ColorConversion.parseHex(hex) {
            let presets: [SRGBColor] = [.red, .orange, .yellow, .green, .blue, .white, .black]
            prefs.annotationColor = presets.first { $0.hexString == parsed.hex } ?? SRGBColor(
                red: parsed.color.red,
                green: parsed.color.green,
                blue: parsed.color.blue
            )
        }
        if let value = validPositiveDouble(forKey: Key.lineWidth) {
            prefs.lineWidth = min(max(CGFloat(value), 1), 24)
        }
        if let value = validPositiveDouble(forKey: Key.fontSize) {
            prefs.fontSize = min(max(CGFloat(value), 10), 72)
        }
        if let value = validPositiveDouble(forKey: Key.opacity) {
            prefs.opacity = min(max(CGFloat(value), 0.1), 1.0)
        }
        if let value = validPositiveDouble(forKey: Key.highlighterOpacity) {
            prefs.highlighterOpacity = min(max(CGFloat(value), 0.1), 1.0)
        }
        loadEnumsAndFlags(into: &prefs)
        prefs.hdrCaptureEnabled = defaults.bool(forKey: Key.hdrCaptureEnabled)
        return prefs
    }

    private func loadEnumsAndFlags(into prefs: inout CapturePreferences) {
        if let raw = defaults.string(forKey: Key.lineStyle), let parsed = AnnotationLineStyle(rawValue: raw) {
            prefs.lineStyle = parsed
        }
        if let raw = defaults.string(forKey: Key.arrowStyle), let parsed = AnnotationArrowStyle(rawValue: raw) {
            prefs.arrowStyle = parsed
        }
        if defaults.object(forKey: Key.shapeFilled) != nil {
            prefs.shapeFilled = defaults.bool(forKey: Key.shapeFilled)
        }
        if defaults.object(forKey: Key.textBackgroundEnabled) != nil {
            prefs.textBackgroundEnabled = defaults.bool(forKey: Key.textBackgroundEnabled)
        }
        if defaults.object(forKey: Key.textStrokeEnabled) != nil {
            prefs.textStrokeEnabled = defaults.bool(forKey: Key.textStrokeEnabled)
        }
        if let raw = defaults.string(forKey: Key.magnifierShape), let parsed = MagnifierShape(rawValue: raw) {
            prefs.magnifierShape = parsed
        }
        if let value = validPositiveDouble(forKey: Key.magnifierFactor) {
            prefs.magnifierFactor = min(max(CGFloat(value), 1.5), 4.0)
        }
        if defaults.object(forKey: Key.magnifierConnectorEnabled) != nil {
            prefs.magnifierConnectorEnabled = defaults.bool(forKey: Key.magnifierConnectorEnabled)
        }
        if defaults.object(forKey: Key.exportStyleEnabled) != nil {
            prefs.exportStyleEnabled = defaults.bool(forKey: Key.exportStyleEnabled)
        }
        if let raw = defaults.string(forKey: Key.sizeUnit), let parsed = SizeDisplayUnit(rawValue: raw) {
            prefs.sizeUnit = parsed
        }
    }

    func save(_ preferences: CapturePreferences) {
        defaults.set(preferences.colorFormat.rawValue, forKey: Key.colorFormat)
        defaults.set(preferences.annotationColor.hexString, forKey: Key.annotationColorHex)
        defaults.set(Double(min(max(preferences.lineWidth, 1), 24)), forKey: Key.lineWidth)
        defaults.set(Double(min(max(preferences.fontSize, 10), 72)), forKey: Key.fontSize)
        defaults.set(Double(min(max(preferences.opacity, 0.1), 1.0)), forKey: Key.opacity)
        defaults.set(Double(min(max(preferences.highlighterOpacity, 0.1), 1.0)), forKey: Key.highlighterOpacity)
        defaults.set(preferences.lineStyle.rawValue, forKey: Key.lineStyle)
        defaults.set(preferences.arrowStyle.rawValue, forKey: Key.arrowStyle)
        defaults.set(preferences.shapeFilled, forKey: Key.shapeFilled)
        defaults.set(preferences.textBackgroundEnabled, forKey: Key.textBackgroundEnabled)
        defaults.set(preferences.textStrokeEnabled, forKey: Key.textStrokeEnabled)
        defaults.set(preferences.magnifierShape.rawValue, forKey: Key.magnifierShape)
        defaults.set(Double(min(max(preferences.magnifierFactor, 1.5), 4.0)), forKey: Key.magnifierFactor)
        defaults.set(preferences.magnifierConnectorEnabled, forKey: Key.magnifierConnectorEnabled)
        defaults.set(preferences.exportStyleEnabled, forKey: Key.exportStyleEnabled)
        defaults.set(preferences.sizeUnit.rawValue, forKey: Key.sizeUnit)
        defaults.set(preferences.hdrCaptureEnabled, forKey: Key.hdrCaptureEnabled)
    }

    /// Resets annotation style, export style, and size unit to defaults while preserving non-style preferences
    /// (color format and HDR capture opt-in). Settings-level full reset uses `resetAll()`.
    @discardableResult
    func resetAnnotationDefaults() -> CapturePreferences {
        let current = load()
        var next = CapturePreferences.default
        next.colorFormat = current.colorFormat
        next.hdrCaptureEnabled = current.hdrCaptureEnabled
        save(next)
        return next
    }

    @discardableResult
    func resetAll() -> CapturePreferences {
        for key in Key.allKeys {
            defaults.removeObject(forKey: key)
        }
        return .default
    }

    private func validPositiveDouble(forKey key: String) -> Double? {
        guard defaults.object(forKey: key) != nil else { return nil }
        let value = defaults.double(forKey: key)
        return value.isFinite && value > 0 ? value : nil
    }
}
