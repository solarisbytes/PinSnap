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

    @Test("目录授权面板打开期间取消 Task 会关闭面板、恢复激活策略，迟到点击不会二次恢复")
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

    @Test("用户主动取消目录面板返回可识别的权限结果并成对恢复激活策略")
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
            Issue.record("取消面板不应返回安装授权")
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
