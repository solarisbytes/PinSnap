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
        case .enabled: L10n.tr("login.enabled", fallback: "已在系统登录项中启用")
        case .disabled: L10n.tr("login.disabled", fallback: "未启用开机自启")
        case .requiresApproval:
            L10n.tr("login.requiresApproval", fallback: "需要在“系统设置 → 通用 → 登录项”中批准允许运行")
        case .notFound: L10n.tr("login.notFound", fallback: "当前运行位置暂不支持注册登录项")
        }
    }
}

@MainActor
protocol LaunchAtLoginProviding: AnyObject {
    var state: LaunchAtLoginState { get }
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState
    func openLoginItemsSettings()
}

/// 基于 macOS 14+ 原生 `SMAppService.mainApp` 的开机自启服务；仅响应用户显式开关操作。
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
