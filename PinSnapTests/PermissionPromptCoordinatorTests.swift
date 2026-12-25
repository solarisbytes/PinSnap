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

    @Test(
        "First trigger only requests system prompt; rapid double press suppresses stacked guidance"
    )
    func firstLaunchRapidDoubleTriggerSuppressesModalOverlay() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = PermissionPromptCoordinator(defaults: defaults)

        #expect(coordinator.decideOnPermissionDenied() == .requestSystemPrompt)
        #expect(coordinator.hasRequestedSystemAccess)
        #expect(coordinator.decideOnPermissionDenied() == .suppressInLaunchDuplicate)
        #expect(coordinator.decideOnPermissionDenied(isManualCheck: true) == .showGuideAlert)
    }

    @Test("After restarting a new instance with prior system authorization requests, show the guidance dialog directly")
    func subsequentLaunchShowsGuideAlert() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstLaunch = PermissionPromptCoordinator(defaults: defaults)
        #expect(firstLaunch.decideOnPermissionDenied() == .requestSystemPrompt)

        let secondLaunch = PermissionPromptCoordinator(defaults: defaults)
        #expect(secondLaunch.decideOnPermissionDenied() == .showGuideAlert)
        #expect(secondLaunch.decideOnPermissionDenied(isManualCheck: true) == .showGuideAlert)
    }

    @Test(
        "Fresh install recheck still triggers system registration instead of permanently skipping"
    )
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
