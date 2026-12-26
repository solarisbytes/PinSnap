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
    static let lastBinaryIdentityKey = "permission.lastBinaryIdentity"

    private let defaults: UserDefaults
    private var hasRequestedThisLaunch = false
    private(set) var needsFreshRegistration: Bool

    init(defaults: UserDefaults = .standard, binaryIdentity: String = AppBinaryIdentity.current()) {
        self.defaults = defaults
        let previousIdentity = defaults.string(forKey: Self.lastBinaryIdentityKey)
        let hadRequestedBefore = defaults.bool(forKey: Self.hasRequestedKey)
        let binaryChanged = previousIdentity != binaryIdentity
        if binaryChanged {
            defaults.removeObject(forKey: Self.hasRequestedKey)
        }
        defaults.set(binaryIdentity, forKey: Self.lastBinaryIdentityKey)
        needsFreshRegistration = binaryChanged && (previousIdentity != nil || hadRequestedBefore)
    }

    func consumeFreshRegistrationRequest() -> Bool {
        guard needsFreshRegistration else { return false }
        needsFreshRegistration = false
        return true
    }

    func recordLaunchRegistrationAttempt() {
        defaults.set(true, forKey: Self.hasRequestedKey)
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
