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

    @Test("Binary identity change clears the prior request flag so the upgraded app re-registers with TCC")
    func binaryIdentityChangeAllowsFreshRegistration() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let original = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:old")
        #expect(original.decideOnPermissionDenied() == .requestSystemPrompt)
        #expect(original.decideOnPermissionDenied(isManualCheck: true) == .showGuideAlert)

        let sameBinary = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:old")
        #expect(sameBinary.decideOnPermissionDenied() == .showGuideAlert)

        let upgraded = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:new")
        #expect(upgraded.decideOnPermissionDenied() == .requestSystemPrompt)
        #expect(upgraded.hasRequestedSystemAccess)
    }

    @Test("Legacy installs without a stored binary identity get one fresh system registration after upgrade")
    func legacyInstallWithoutBinaryIdentityAllowsFreshRegistration() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: PermissionPromptCoordinator.hasRequestedKey)

        let upgraded = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:new")
        #expect(upgraded.decideOnPermissionDenied() == .requestSystemPrompt)
        #expect(upgraded.hasRequestedSystemAccess)
    }

    @Test("Fresh install does not request launch registration; binary change does and consumes once")
    func freshRegistrationFlagLifecycle() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fresh = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:first")
        #expect(!fresh.needsFreshRegistration)
        #expect(!fresh.consumeFreshRegistrationRequest())

        let upgraded = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:second")
        #expect(upgraded.needsFreshRegistration)
        #expect(upgraded.consumeFreshRegistrationRequest())
        #expect(!upgraded.needsFreshRegistration)
        #expect(!upgraded.consumeFreshRegistrationRequest())

        upgraded.recordLaunchRegistrationAttempt()
        #expect(upgraded.hasRequestedSystemAccess)
        #expect(upgraded.decideOnPermissionDenied() == .showGuideAlert)
    }

    @Test("Legacy installs without a stored identity are flagged for launch registration")
    func legacyInstallNeedsFreshRegistration() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: PermissionPromptCoordinator.hasRequestedKey)

        let upgraded = PermissionPromptCoordinator(defaults: defaults, binaryIdentity: "cdhash:new")
        #expect(upgraded.needsFreshRegistration)
    }

    @Test("App binary identity is non-empty and stable within the running process")
    func appBinaryIdentityIsStable() {
        let first = AppBinaryIdentity.current()
        let second = AppBinaryIdentity.current()
        #expect(!first.isEmpty)
        #expect(first == second)
        #expect(first.hasPrefix("cdhash:") || first.hasPrefix("version:"))
    }

    @Test("App binary identity falls back to version and build when cdhash is unavailable")
    func appBinaryIdentityFallback() {
        #expect(AppBinaryIdentity.makeIdentity(cdhash: "abc", shortVersion: "1.2.3", build: "4") == "cdhash:abc")
        #expect(AppBinaryIdentity.makeIdentity(cdhash: "", shortVersion: "1.2.3", build: "4") == "version:1.2.3(4)")
        #expect(AppBinaryIdentity.makeIdentity(cdhash: nil, shortVersion: "1.2.3", build: "4") == "version:1.2.3(4)")
    }
}
