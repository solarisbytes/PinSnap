import Foundation
@testable import PinSnap
import ServiceManagement
import Testing

@MainActor
struct LaunchAtLoginServiceTests {
    private final class MockLaunchAtLoginService: LaunchAtLoginProviding {
        var state: LaunchAtLoginState
        var nextError: Error?
        var nextStateAfterEnable: LaunchAtLoginState = .enabled
        var openSettingsCallCount = 0
        var lastRequestedEnabled: Bool?

        init(state: LaunchAtLoginState = .disabled) {
            self.state = state
        }

        func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState {
            lastRequestedEnabled = enabled
            if let nextError { throw nextError }
            state = enabled ? nextStateAfterEnable : .disabled
            return state
        }

        func openLoginItemsSettings() {
            openSettingsCallCount += 1
        }
    }

    @Test("SMAppService.Status 映射准确")
    func mapStatusCoversAllKnownCases() {
        #expect(SystemLaunchAtLoginService.mapStatus(.enabled) == .enabled)
        #expect(SystemLaunchAtLoginService.mapStatus(.notRegistered) == .disabled)
        #expect(SystemLaunchAtLoginService.mapStatus(.requiresApproval) == .requiresApproval)
        #expect(SystemLaunchAtLoginService.mapStatus(.notFound) == .notFound)
    }

    @Test("开机自启状态属性与开关回写正确")
    func stateTransitionsAndApprovalFlag() throws {
        let mock = MockLaunchAtLoginService(state: .disabled)
        #expect(!mock.state.isOn)

        mock.nextStateAfterEnable = .requiresApproval
        let pending = try mock.setEnabled(true)
        #expect(pending == .requiresApproval)
        #expect(pending.isOn)
        #expect(pending.statusDescription.contains("批准"))
        #expect(mock.lastRequestedEnabled == true)

        let off = try mock.setEnabled(false)
        #expect(off == .disabled)
        #expect(!off.isOn)
        #expect(mock.lastRequestedEnabled == false)

        mock.openLoginItemsSettings()
        #expect(mock.openSettingsCallCount == 1)
    }

    @Test("注册失败抛出错误且不篡改原有状态")
    func setEnabledFailurePreservesState() {
        let mock = MockLaunchAtLoginService(state: .disabled)
        mock.nextError = CocoaError(.fileWriteNoPermission)
        #expect(throws: CocoaError.self) {
            _ = try mock.setEnabled(true)
        }
        #expect(mock.state == .disabled)
    }
}
