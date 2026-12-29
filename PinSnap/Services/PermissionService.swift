import AppKit
import CoreGraphics
import Foundation

@MainActor
protocol ScreenCapturePermissionProviding: AnyObject, Sendable {
    var isGranted: Bool { get }
    @discardableResult
    func requestAccess() -> Bool
    func openSystemSettings() -> Bool
}

@MainActor
final class PermissionService: ScreenCapturePermissionProviding {
    static let screenCaptureSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

    var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    func requestAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func openSystemSettings() -> Bool {
        guard let url = URL(string: Self.screenCaptureSettingsURL) else { return false }
        return NSWorkspace.shared.open(url)
    }
}
