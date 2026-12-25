import AppKit
@testable import PinSnap
import Testing

@MainActor
struct ImageSaveActivationTests {
    @MainActor
    private final class RecordingActivationController: SavePanelActivationControlling {
        var events: [String] = []
        func activateForSavePanel() -> NSApplication.ActivationPolicy? {
            events.append("activate")
            return .accessory
        }

        func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?) {
            events.append("restore:\(previousPolicy?.rawValue ?? -1)")
        }
    }

    private func makeTestImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        return try #require(context.makeImage())
    }

    private struct Fixture {
        let service: ImageSaveService
        let controller: RecordingActivationController
        let suiteName: String
        let directory: URL
    }

    private func makeService() throws -> Fixture {
        let suiteName = "PinSnapTests.Activation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-activation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let controller = RecordingActivationController()
        let service = ImageSaveService(defaults: defaults)
        service.activationController = controller
        return Fixture(service: service, controller: controller, suiteName: suiteName, directory: directory)
    }

    @Test("ImageSaveService elevates and restores activation policy in pairs across save, cancel, and abort paths")
    func savePanelActivationPolicyIsAlwaysRestored() async throws {
        let fixture = try makeService()
        let service = fixture.service
        let controller = fixture.controller
        defer {
            UserDefaults(suiteName: fixture.suiteName)?.removePersistentDomain(forName: fixture.suiteName)
            try? FileManager.default.removeItem(at: fixture.directory)
        }
        let targetURL = fixture.directory.appendingPathComponent("saved.png")
        let image = try makeTestImage(width: 8, height: 8)
        let expected = ["activate", "panel", "restore:\(NSApplication.ActivationPolicy.accessory.rawValue)"]

        service.panelRunner = { _, completion in
            controller.events.append("panel")
            completion(targetURL)
        }
        guard case .saved = await service.saveImageWithPanelAsync(image, preferredFormat: .png) else {
            Issue.record("Expected save to succeed")
            return
        }
        #expect(controller.events == expected)

        controller.events.removeAll()
        service.panelRunner = { _, completion in
            controller.events.append("panel")
            completion(nil)
        }
        guard case .cancelled = await service.saveImageWithPanelAsync(image, preferredFormat: .png) else {
            Issue.record("Expected cancellation")
            return
        }
        #expect(controller.events == expected)

        controller.events.removeAll()
        var pendingCompletion: ((URL?) -> Void)?
        service.panelRunner = { _, completion in
            controller.events.append("panel")
            pendingCompletion = completion
        }
        let abortTask = Task { await service.saveImageWithPanelAsync(image, preferredFormat: .png) }
        for _ in 0 ..< 1000 where pendingCompletion == nil {
            await Task.yield()
        }
        service.cancelActiveSave()
        guard case .cancelled = await abortTask.value else {
            Issue.record("Expected cancelActiveSave to return cancelled")
            return
        }
        pendingCompletion?(targetURL)
        #expect(controller.events == expected)
    }
}
