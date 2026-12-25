import Foundation
import ServiceManagement

enum LaunchAtLoginState: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case notFound

    var isOn: Bool {
        self == .enabled || self == .requiresApproval
    }

    var statusDescription: String {
        switch self {
        case .enabled: L10n.tr("login.enabled")
        case .disabled: L10n.tr("login.disabled")
        case .requiresApproval:
            L10n.tr("login.requiresApproval")
        case .notFound: L10n.tr("login.notFound")
        }
    }
}

@MainActor
protocol LaunchAtLoginProviding: AnyObject {
    var state: LaunchAtLoginState { get }
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState
    func openLoginItemsSettings()
}

/// Launch-at-login service based on macOS 14+ native `SMAppService.mainApp`; reacts only to explicit user toggle
/// actions.
@MainActor
final class SystemLaunchAtLoginService: LaunchAtLoginProviding {
    var state: LaunchAtLoginState {
        Self.mapStatus(SMAppService.mainApp.status)
    }

    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled {
                try service.register()
            }
        } else if service.status == .enabled || service.status == .requiresApproval {
            try service.unregister()
        }
        return Self.mapStatus(service.status)
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func mapStatus(_ status: SMAppService.Status) -> LaunchAtLoginState {
        switch status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        case .notRegistered: .disabled
        @unknown default: .disabled
        }
    }
}
