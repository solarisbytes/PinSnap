import Foundation
@testable import PinSnap
import Testing

struct PermissionPromptCoordinatorTests {
    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "PinSnapTests.PermissionPrompt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test("全新首次触发仅请求系统框，同进程连按两次抑制叠加引导框")
    func firstLaunchRapidDoubleTriggerSuppressesModalOverlay() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = PermissionPromptCoordinator(defaults: defaults)

        #expect(coordinator.decideOnPermissionDenied() == .requestSystemPrompt)
        #expect(coordinator.hasRequestedSystemAccess)
        #expect(coordinator.decideOnPermissionDenied() == .suppressInLaunchDuplicate)
        #expect(coordinator.decideOnPermissionDenied(isManualCheck: true) == .showGuideAlert)
    }

    @Test("重启新实例后已请求过系统授权时直接弹出引导框")
    func subsequentLaunchShowsGuideAlert() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstLaunch = PermissionPromptCoordinator(defaults: defaults)
        #expect(firstLaunch.decideOnPermissionDenied() == .requestSystemPrompt)

        let secondLaunch = PermissionPromptCoordinator(defaults: defaults)
        #expect(secondLaunch.decideOnPermissionDenied() == .showGuideAlert)
        #expect(secondLaunch.decideOnPermissionDenied(isManualCheck: true) == .showGuideAlert)
    }

    @Test("全新安装主动点击重新检查权限仍会触发系统注册而非永久跳过")
    func freshInstallManualCheckTriggersSystemPrompt() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = PermissionPromptCoordinator(defaults: defaults)

        #expect(!coordinator.hasRequestedSystemAccess)
        #expect(coordinator.decideOnPermissionDenied(isManualCheck: true) == .requestSystemPrompt)
        #expect(coordinator.hasRequestedSystemAccess)
        #expect(coordinator.decideOnPermissionDenied() == .suppressInLaunchDuplicate)
    }
}
