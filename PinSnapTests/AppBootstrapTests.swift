import AppKit
import Testing

@MainActor
struct AppBootstrapTests {
    @Test("Background menu bar app launches in accessory mode")
    func runsAsAccessoryApplication() {
        #expect(NSApplication.shared.activationPolicy() == .accessory)
    }
}
