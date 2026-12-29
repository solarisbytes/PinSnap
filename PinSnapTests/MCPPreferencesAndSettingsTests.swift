import AppKit
import Foundation
import os
@testable import PinSnap
import Testing

@MainActor
struct MCPPreferencesAndSettingsTests {
    private final class StubLoginService: LaunchAtLoginProviding {
        var state: LaunchAtLoginState = .disabled
        func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginState { state = enabled ? .enabled :
            .disabled; return state
        }

        func openLoginItemsSettings() {}
    }

    @Test("MCPPreferencesStore defaults OFF/43789, validates range, falls back on invalid persisted values")
    func preferencesStoreDefaultsAndNormalization() throws {
        let suite = "PinSnapTests.MCPPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MCPPreferencesStore(defaults: defaults)

        #expect(store.load() == MCPPreferences(enabled: false, port: 43789))
        store.save(MCPPreferences(enabled: true, port: 51234))
        #expect(store.load() == MCPPreferences(enabled: true, port: 51234))

        for invalid in [0, 80, 1023, 65536, -1, 999_999] {
            defaults.set(invalid, forKey: "mcpServerPort")
            #expect(store.load().port == 43789, "Persisted port \(invalid) must normalize to 43789")
            #expect(store.load().enabled)
        }
        store.save(MCPPreferences(enabled: true, port: 70000))
        #expect(store.load().port == 43789)
        #expect(MCPPreferences.validPortRange.contains(1024) && MCPPreferences.validPortRange.contains(65535))
    }

    @Test("MCPCopyConfigAction writes fake clipboard ONLY on explicit perform, never on other paths or failures")
    func copyConfigActionOnlyExplicitAction() async throws {
        let copies = OSAllocatedUnfairLock(initialState: [String]())
        let tokenStore = FakeTokenStore(initialToken: testMCPToken)
        let factory = FakeListenerFactory()
        let tool = FakeMCPToolExecutor()
        let controller = MCPServerController(
            tokenStore: tokenStore,
            sessionRegistry: MCPSessionRegistry(),
            toolExecutor: tool,
            makeListener: { port in factory.make(port: port) }
        )
        await controller.start()

        let writeClipboard: @MainActor (String) -> Void = { value in
            copies.withLock { $0.append(value) }
        }
        let action = MCPCopyConfigAction(
            makeSnippet: { try await controller.makeClientConfigSnippet() },
            writeClipboard: writeClipboard
        )
        // Other operations before clicking Copy do not touch clipboard writer
        #expect(copies.withLock { $0.count } == 0)
        _ = try await controller.makeClientConfigSnippet()
        #expect(copies.withLock { $0.count } == 0)

        let performed = await action.perform()
        #expect(performed)
        let written = copies.withLock { $0 }
        #expect(written.count == 1)
        #expect(written[0].contains("Bearer \(testMCPToken)"))
        #expect(written[0].contains("http://127.0.0.1:43789/mcp"))

        // Tools/JSON-RPC executor path cannot trigger clipboard action (writer not shared with tools)
        _ = await tool.callTool(input: .listDisplays, negotiatedVersion: "2025-06-18")
        await controller.handleSessionBecameInactive()
        #expect(copies.withLock { $0.count } == 1)

        let failingAction = MCPCopyConfigAction(
            makeSnippet: { throw MCPTokenStoreError.keychain(errSecIO) },
            writeClipboard: writeClipboard
        )
        let mcpCheck1 = await failingAction.perform() == false
        #expect(mcpCheck1)
        #expect(copies.withLock { $0.count } == 1)
        await controller.stop()
    }

    @Test("Settings general tab MCP snapshot roundtrip via Save button and invalid port blocks apply")
    func settingsSnapshotAndPortValidation() throws {
        let suite = "PinSnapTests.MCPSettings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saveStore = SavePreferencesStore(defaults: defaults)

        var applied: AppSettingsSnapshot?
        let initial = AppSettingsSnapshot(
            shortcuts: [:],
            ignoredBundleIDs: [],
            copyAsFileEnabled: false,
            mcpServerEnabled: true,
            mcpServerPort: 45123
        )
        #expect(AppSettingsSnapshot(shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false)
            .mcpServerEnabled == false)
        #expect(AppSettingsSnapshot(shortcuts: [:], ignoredBundleIDs: [], copyAsFileEnabled: false)
            .mcpServerPort == 43789)

        let windowController = ShortcutSettingsWindowController(
            snapshot: initial,
            launchAtLoginService: StubLoginService(),
            savePreferencesStore: saveStore,
            initialTab: .general,
            onApply: { snapshot in applied = snapshot; return true }
        )
        windowController.loadWindow()
        let contentView = try #require(windowController.window?.contentView)
        let portField = try #require(findViews(contentView, ofType: NSTextField.self).first {
            $0.stringValue == "45123"
        })
        portField.stringValue = "65535"
        clickSaveButton(in: contentView)
        #expect(applied?.mcpServerEnabled == true)
        #expect(applied?.mcpServerPort == 65535)

        // Invalid port on Save must not apply snapshot and must keep window open
        applied = nil
        portField.stringValue = "80"
        clickSaveButton(in: contentView)
        #expect(applied == nil)
        #expect(portField.stringValue == "80")
        windowController.close()
    }

    @Test("Settings general tab standalone port validation and MCP status strings never include token")
    func statusStringsAndStandaloneTabValidation() {
        let previousLanguage = L10n.overrideLanguage
        L10n.overrideLanguage = .en
        defer { L10n.overrideLanguage = previousLanguage }

        let tab = SettingsGeneralTabView(launchAtLoginService: StubLoginService())
        for (port, valid) in [(1024, true), (65535, true), (1023, false), (65536, false), (43789, true)] {
            tab.mcpServerPort = port
            #expect(tab.isMCPPortValid == valid, "Port \(port) validity expected \(valid)")
        }
        tab.mcpServerEnabled = true
        #expect(tab.mcpServerEnabled)

        let running = AppDelegate.mcpStatusText(state: .running(port: 45123), configuredPort: 45123)
        #expect(running.0 == "Listening on http://127.0.0.1:45123/mcp (loopback only)" && !running.1)
        let off = AppDelegate.mcpStatusText(state: .stopped, configuredPort: 43789)
        #expect(off.0 == "Off" && !off.1)
        let portInUse = AppDelegate.mcpStatusText(state: .failed(.portInUse), configuredPort: 43789)
        #expect(portInUse.1 && portInUse.0.contains("43789"))
        let keychain = AppDelegate.mcpStatusText(state: .failed(.keychainUnavailable(-25308)), configuredPort: 43789)
        #expect(keychain.1 && keychain.0.contains("-25308"))
        for (text, _) in [running, off, portInUse, keychain] {
            #expect(!text.contains(testMCPToken))
        }
    }
}

@MainActor
private func findViews<T: NSView>(_ root: NSView, ofType type: T.Type) -> [T] {
    var result: [T] = []
    if let typed = root as? T { result.append(typed) }
    for subview in root.subviews { result += findViews(subview, ofType: type) }
    return result
}

@MainActor
private func clickSaveButton(in contentView: NSView) {
    let buttons = findViews(contentView, ofType: NSButton.self)
    if let save = buttons.first(where: { $0.keyEquivalent == "\r" }) {
        save.performClick(nil)
    }
}
