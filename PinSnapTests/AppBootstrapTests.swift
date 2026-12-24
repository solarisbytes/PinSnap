import AppKit
import Testing

@MainActor
struct AppBootstrapTests {
    @Test("后台菜单栏应用以 accessory 模式启动")
    func runsAsAccessoryApplication() {
        #expect(NSApplication.shared.activationPolicy() == .accessory)
    }
}
