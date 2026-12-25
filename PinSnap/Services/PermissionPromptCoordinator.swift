import Foundation

enum PermissionDeniedAction: Equatable {
    case requestSystemPrompt
    case suppressInLaunchDuplicate
    case showGuideAlert
}

/// 统一管理屏幕录制未授权时的弹窗状态机，避免首次连按快捷键叠加系统框与引导框。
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
