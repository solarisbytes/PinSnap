import Foundation

enum PermissionDeniedAction: Equatable {
    case requestSystemPrompt
    case suppressInLaunchDuplicate
    case showGuideAlert
}

/// Manages the dialog state machine when screen recording is unauthorized, avoiding stacked system and guidance dialogs
/// from rapid initial shortcut presses.
final class PermissionPromptCoordinator {
    static let hasRequestedKey = "permission.hasRequestedScreenCaptureAccess"

    private let defaults: UserDefaults
    private var hasRequestedThisLaunch = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasRequestedSystemAccess: Bool {
        defaults.bool(forKey: Self.hasRequestedKey)
    }

    func decideOnPermissionDenied(isManualCheck: Bool = false) -> PermissionDeniedAction {
        if !hasRequestedSystemAccess {
            defaults.set(true, forKey: Self.hasRequestedKey)
            hasRequestedThisLaunch = true
            return .requestSystemPrompt
        }
        if !isManualCheck, hasRequestedThisLaunch {
            return .suppressInLaunchDuplicate
        }
        return .showGuideAlert
    }
}
