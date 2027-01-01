import Foundation

extension StatusBarController {
    static func normalizedVersionLabel(_ rawVersion: String) -> String {
        var trimmed = rawVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        let clean = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "v0.0.0" : "v\(clean)"
    }

    static func versionMenuTitle(currentVersion: String, availableUpdateVersion: String?) -> String {
        let current = normalizedVersionLabel(currentVersion)
        guard let availableUpdateVersion else {
            return L10n.format("status.version.current", current)
        }
        let next = normalizedVersionLabel(availableUpdateVersion)
        return L10n.format("status.version.currentWithUpdate", current, next)
    }

    static func updateAvailableMenuTitle(version: String) -> String {
        L10n.format("status.updateAvailableTitle", normalizedVersionLabel(version))
    }

    static func statusToolTip(currentVersion: String) -> String {
        L10n.format("app.tooltip.base", normalizedVersionLabel(currentVersion))
    }

    static func aboutMenuTitle(currentVersion: String) -> String {
        L10n.format("menu.about", normalizedVersionLabel(currentVersion))
    }
}
