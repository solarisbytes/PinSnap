import Foundation

struct AppPreferences: Equatable, Sendable {
    var magnifierEnabled = true
    var windowSnappingEnabled = false
    var copyAsFileEnabled = false
    var delayedCaptureSeconds = 3
    var defaultPinShadowEnabled = true
    var defaultPinCornerRadius: CGFloat = PinGeometry.defaultCornerRadius
}

@MainActor
final class AppPreferencesStore {
    private enum Key {
        static let magnifierEnabled = "capture.magnifierEnabled"
        static let windowSnappingEnabled = "capture.windowSnappingEnabled"
        static let copyAsFileEnabled = "capture.copyAsFileEnabled"
        static let delayedCaptureSeconds = "capture.delayedSeconds"
        static let defaultPinShadowEnabled = "pin.defaultShadowEnabled"
        static let defaultPinCornerRadius = "pin.defaultCornerRadius"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AppPreferences {
        var prefs = AppPreferences()
        if defaults.object(forKey: Key.magnifierEnabled) != nil {
            prefs.magnifierEnabled = defaults.bool(forKey: Key.magnifierEnabled)
        }
        if defaults.object(forKey: Key.windowSnappingEnabled) != nil {
            prefs.windowSnappingEnabled = defaults.bool(forKey: Key.windowSnappingEnabled)
        }
        if defaults.object(forKey: Key.copyAsFileEnabled) != nil {
            prefs.copyAsFileEnabled = defaults.bool(forKey: Key.copyAsFileEnabled)
        }
        if defaults.object(forKey: Key.delayedCaptureSeconds) != nil {
            prefs.delayedCaptureSeconds = min(max(defaults.integer(forKey: Key.delayedCaptureSeconds), 1), 15)
        }
        if defaults.object(forKey: Key.defaultPinShadowEnabled) != nil {
            prefs.defaultPinShadowEnabled = defaults.bool(forKey: Key.defaultPinShadowEnabled)
        }
        if defaults.object(forKey: Key.defaultPinCornerRadius) != nil {
            prefs.defaultPinCornerRadius = PinGeometry.clampedCornerRadius(
                CGFloat(defaults.double(forKey: Key.defaultPinCornerRadius))
            )
        }
        return prefs
    }

    func save(_ prefs: AppPreferences) {
        defaults.set(prefs.magnifierEnabled, forKey: Key.magnifierEnabled)
        defaults.set(prefs.windowSnappingEnabled, forKey: Key.windowSnappingEnabled)
        defaults.set(prefs.copyAsFileEnabled, forKey: Key.copyAsFileEnabled)
        defaults.set(min(max(prefs.delayedCaptureSeconds, 1), 15), forKey: Key.delayedCaptureSeconds)
        defaults.set(prefs.defaultPinShadowEnabled, forKey: Key.defaultPinShadowEnabled)
        defaults.set(
            Double(PinGeometry.clampedCornerRadius(prefs.defaultPinCornerRadius)),
            forKey: Key.defaultPinCornerRadius
        )
    }
}
