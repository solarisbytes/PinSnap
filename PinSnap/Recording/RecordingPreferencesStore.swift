import Foundation

@MainActor
final class RecordingPreferencesStore {
    private enum Key {
        static let fps = "record.preferences.fps"
        static let resolutionCap = "record.preferences.resolutionCap"
        static let showsCursor = "record.preferences.showsCursor"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var fps: Int {
        get { defaults.integer(forKey: Key.fps) == 60 ? 60 : 30 }
        set { defaults.set(newValue == 60 ? 60 : 30, forKey: Key.fps) }
    }

    var resolutionCap: RecordingResolutionCap {
        get {
            defaults.string(forKey: Key.resolutionCap)
                .flatMap(RecordingResolutionCap.init(rawValue:)) ?? .native
        }
        set { defaults.set(newValue.rawValue, forKey: Key.resolutionCap) }
    }

    var showsCursor: Bool {
        get {
            defaults.object(forKey: Key.showsCursor) != nil
                ? defaults.bool(forKey: Key.showsCursor)
                : true
        }
        set { defaults.set(newValue, forKey: Key.showsCursor) }
    }

    func makeConfiguration(budget: RecordingBudget = .default) -> RecordingConfiguration {
        RecordingConfiguration(
            fps: fps,
            resolutionCap: resolutionCap,
            showsCursor: showsCursor,
            budget: budget
        )
    }
}
