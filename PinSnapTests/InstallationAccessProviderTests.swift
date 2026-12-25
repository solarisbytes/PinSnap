import AppKit
@testable import PinSnap
import Testing

@MainActor
struct InstallationAccessProviderTests {
    @MainActor
    private final class RecordingActivation: DirectoryPanelActivationControlling {
        var events: [String] = []

        func activateForDirectoryPanel() -> NSApplication.ActivationPolicy? {
            events.append("activate")
            return .accessory
        }

        func restoreAfterDirectoryPanel(previousPolicy: NSApplication.ActivationPolicy?) {
            events.append("restore:\(previousPolicy?.rawValue ?? -1)")
        }
    }

    @Test(
        "Cancelling Task while directory panel open closes panel and restores policy; late click does not restore twice"
    )
    func cancellingTaskClosesPanelAndRestoresPolicyOnce() async throws {
        let suiteName = "PinSnapTests.DirectoryAccess.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DirectoryAccessTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }

        let activation = RecordingActivation()
        let provider = InstallationAccessProvider(
            defaults: defaults,
            activationController: activation,
            writableDirectoryOverride: { _ in false }
        )
        var lateCompletion: ((URL?) -> Void)?
        let panelShown = EventExpectation()
        provider.panelRunner = { _, completion in
            activation.events.append("panel")
            lateCompletion = completion
            panelShown.signal()
        }

        let target = root.appendingPathComponent("PinSnap.app")
        let task = Task { try? await provider.acquireAccess(for: target) }
        await panelShown.wait()
        #expect(provider.hasPendingPanel)
        task.cancel()
        let result = await task.value
        #expect(result == nil)
        #expect(!provider.hasPendingPanel)
        #expect(activation.events == [
            "activate",
            "panel",
            "restore:\(NSApplication.ActivationPolicy.accessory.rawValue)"
        ])

        let late = lateCompletion
        late?(root)
        await Task.yield()
        await Task.yield()
        #expect(!provider.hasPendingPanel)
        #expect(activation.events.count == 3)
    }

    @Test(
        "User-cancelling directory panel returns identifiable authorization result and restores policy in pairs"
    )
    func userCancelPanelRestoresActivation() async throws {
        let suiteName = "PinSnapTests.DirectoryAccess.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let activation = RecordingActivation()
        let provider = InstallationAccessProvider(
            defaults: defaults,
            activationController: activation,
            writableDirectoryOverride: { _ in false }
        )
        provider.panelRunner = { _, completion in
            activation.events.append("panel")
            completion(nil)
        }
        let root = FileManager.default.temporaryDirectory
        do {
            _ = try await provider.acquireAccess(for: root.appendingPathComponent("PinSnap.app"))
            Issue.record("Cancelling the panel should not grant installation authorization")
        } catch let error as UpdateInstallError {
            #expect(error == .destinationNotWritable)
        }
        #expect(!provider.hasPendingPanel)
        #expect(activation.events.count == 3)
        #expect(activation.events.first == "activate")
        #expect(activation.events.last?.hasPrefix("restore:") == true)
    }
}

@MainActor
private final class EventExpectation {
    private var continuation: CheckedContinuation<Void, Never>?
    private var signaled = false

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func signal() {
        guard !signaled else { return }
        signaled = true
        continuation?.resume()
        continuation = nil
    }
}
