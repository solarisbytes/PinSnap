import Foundation

extension ShortcutSettingsWindowController {
    static func normalizedSettingsSnapshot(_ snapshot: AppSettingsSnapshot) -> AppSettingsSnapshot {
        var normalized = snapshot
        normalized.ignoredBundleIDs = ShortcutStore.normalizeBundleIdentifiers(snapshot.ignoredBundleIDs)
        normalized.defaultDirectoryChange = .unchanged
        return normalized
    }
}
