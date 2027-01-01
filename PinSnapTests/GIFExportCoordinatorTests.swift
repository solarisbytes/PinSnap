import AppKit
import Foundation
@testable import PinSnap
import Testing

@MainActor
private final class FakeGIFProgressWindow: GIFExportProgressPresenting {
    var onCancel: (() -> Void)?
    var showCount = 0
    var updateCount = 0
    var closeCount = 0

    func show() { showCount += 1 }
    func update(progress _: Double) { updateCount += 1 }
    func close() { closeCount += 1 }
}

private final class GIFExportContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    func store(_ value: CheckedContinuation<Void, Never>) {
        lock.withLock { continuation = value }
    }

    func resume() {
        let value = lock.withLock {
            let current = continuation
            continuation = nil
            return current
        }
        value?.resume()
    }
}

private final class GIFStartSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var didSignal = false
    private var continuation: CheckedContinuation<Void, Never>?

    func signal() {
        let pending = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            didSignal = true
            let current = continuation
            continuation = nil
            return current
        }
        pending?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeImmediately = lock.withLock { () -> Bool in
                if didSignal { return true }
                self.continuation = continuation
                return false
            }
            if resumeImmediately { continuation.resume() }
        }
    }
}

@MainActor
struct GIFExportCoordinatorTests {
    @Test("Saved MP4 can be exported repeatedly and long sources require explicit interval")
    func repeatedExportsAndExplicitLongRange() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let calls = TestLockBox<[GIFExportOptions]>([])
        var duration: TimeInterval = 4
        let coordinator = GIFExportCoordinator(
            stagingDirectoryURL: root.appendingPathComponent("staging"),
            exportHandler: { _, targetURL, options, _ in
                calls.update { $0.append(options) }
                try Data("gif".utf8).write(to: targetURL)
                return GIFExportResult(url: targetURL, frameCount: 3)
            },
            progressWindowFactory: { FakeGIFProgressWindow() }
        )
        coordinator.sourceDurationProvider = { _ in duration }
        coordinator.panelRunner = { panel, completion in
            #expect(panel.allowedContentTypes.contains(where: { $0.identifier == "com.compuserve.gif" }))
            completion(root.appendingPathComponent("out-\(calls.get().count).gif"))
        }
        coordinator.intervalResolver = { _ in GIFExportOptions(startTime: 5, duration: 10) }

        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        duration = 30
        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        #expect(calls.get().count == 2)
        #expect(calls.get().first?.startTime == 0)
        #expect(calls.get().last?.startTime == 5)
        #expect(calls.get().last?.duration == 10)
        #expect(!coordinator.isExporting)
        #expect(coordinator.lastExportedURL?.lastPathComponent == "out-1.gif")
    }

    @Test("Panel cancellation never invokes encoder and active export ignores duplicate starts")
    func panelCancelAndReentry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let exportCount = TestLockBox(0)
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, targetURL, _, _ in
                exportCount.update { $0 += 1 }
                return GIFExportResult(url: targetURL, frameCount: 1)
            },
            progressWindowFactory: { FakeGIFProgressWindow() }
        )
        coordinator.sourceDurationProvider = { _ in 2 }
        coordinator.panelRunner = { _, completion in completion(nil) }
        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        #expect(exportCount.get() == 0 && !coordinator.isExporting)

        let gate = GIFExportContinuationBox()
        let signal = GIFStartSignal()
        coordinator.panelRunner = { _, completion in completion(root.appendingPathComponent("result.gif")) }
        coordinator.exportHandler = { _, targetURL, _, _ in
            exportCount.update { $0 += 1 }
            signal.signal()
            await withCheckedContinuation { continuation in gate.store(continuation) }
            return GIFExportResult(url: targetURL, frameCount: 1)
        }
        coordinator.exportLastRecording(from: sourceURL)
        await signal.wait()
        coordinator.exportLastRecording(from: sourceURL)
        #expect(exportCount.get() == 1 && coordinator.isExporting)
        gate.resume()
        await coordinator.waitForCurrentExport()
        #expect(!coordinator.isExporting)
    }

    @Test("Cancel reaches active encoder task and closes progress without reporting success")
    func activeExportCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let signal = GIFStartSignal()
        let progress = FakeGIFProgressWindow()
        let statuses = TestLockBox<[String]>([])
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, _, _, _ in
                signal.signal()
                while !Task.isCancelled { await Task.yield() }
                throw CancellationError()
            },
            progressWindowFactory: { progress }
        )
        coordinator.sourceDurationProvider = { _ in 2 }
        coordinator.panelRunner = { _, completion in completion(root.appendingPathComponent("result.gif")) }
        coordinator.onStatusMessage = { message in statuses.update { $0.append(message) } }
        coordinator.exportLastRecording(from: sourceURL)
        await signal.wait()
        #expect(progress.showCount == 1)
        coordinator.cancelExport()
        await coordinator.waitForCurrentExport()
        #expect(!coordinator.isExporting && progress.closeCount >= 1)
        #expect(statuses.get() == [L10n.tr("gif.status.cancelled")])
    }

    @Test("Source access is reacquired for conversion, absent during user UI, and released on every path")
    func sourceScopeLifecycle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let activeScopes = TestLockBox(0)
        let acquireCount = TestLockBox(0)
        let releaseCount = TestLockBox(0)
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, targetURL, _, _ in
                #expect(activeScopes.get() == 1)
                return GIFExportResult(url: targetURL, frameCount: 2)
            },
            progressWindowFactory: { FakeGIFProgressWindow() }
        )
        coordinator.sourceAccessProvider = { _ in
            activeScopes.update { $0 += 1 }
            acquireCount.update { $0 += 1 }
            return {
                activeScopes.update { $0 -= 1 }
                releaseCount.update { $0 += 1 }
            }
        }
        coordinator.sourceDurationProvider = { _ in
            #expect(activeScopes.get() == 1)
            return 30
        }
        coordinator.intervalResolver = { _ in
            #expect(activeScopes.get() == 0)
            return GIFExportOptions(startTime: 2, duration: 10)
        }
        coordinator.panelRunner = { _, completion in
            #expect(activeScopes.get() == 0)
            completion(root.appendingPathComponent("result.gif"))
        }

        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        #expect(activeScopes.get() == 0)
        #expect(acquireCount.get() == 2 && releaseCount.get() == 2)
    }

    @Test("Source scope failures release scope and surface actionable errors without encoding")
    func sourceScopeFailurePaths() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)
        let activeScopes = TestLockBox(0)
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, targetURL, _, _ in
                Issue.record("Encoder must not run without source access")
                return GIFExportResult(url: targetURL, frameCount: 0)
            },
            progressWindowFactory: { FakeGIFProgressWindow() }
        )
        coordinator.sourceDurationProvider = { _ in 2 }
        coordinator.sourceAccessProvider = { _ in nil }
        let errors = TestLockBox(0)
        coordinator.onError = { _, _ in errors.update { $0 += 1 } }
        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        #expect(errors.get() == 1 && activeScopes.get() == 0 && !coordinator.isExporting)

        coordinator.sourceAccessProvider = { _ in
            activeScopes.update { $0 += 1 }
            return { activeScopes.update { $0 -= 1 } }
        }
        coordinator.sourceDurationProvider = { _ in throw NSError(domain: "GIFExportTests", code: 1) }
        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()
        #expect(errors.get() == 2 && activeScopes.get() == 0)
    }

    @Test("Long-range interval panel cancellation closes its window and completes once")
    func intervalPanelCancellationClosesWindow() {
        let result = TestLockBox<GIFExportOptions?>(nil)
        let callbacks = TestLockBox(0)
        let session = GIFExportIntervalPanelSession(sourceDuration: 30) { _, options in
            result.update { $0 = options }
            callbacks.update { $0 += 1 }
        }
        session.show()
        #expect(session.isPresenting)
        session.cancel()
        session.cancel()
        #expect(!session.isPresenting && result.get() == nil && callbacks.get() == 1)
    }

    @Test("Async interval session resumes nil on task cancellation and leaves no active panel")
    func asyncIntervalCancellationReleasesContinuation() async {
        let task = Task { @MainActor in
            await GIFExportIntervalAlert.resolve(sourceDuration: 30)
        }
        for _ in 0 ..< 100 where !GIFExportIntervalAlert.isActive {
            await Task.yield()
        }
        #expect(GIFExportIntervalAlert.isActive)
        task.cancel()
        let value = await task.value
        #expect(value == nil && !GIFExportIntervalAlert.isActive)
    }

    @Test("Late progress from an earlier export cannot update a newer progress window")
    func staleProgressIgnored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: sourceURL)

        let oldProgress = TestLockBox<(@Sendable (Double) -> Void)?>(nil)
        let presenters = TestLockBox<[FakeGIFProgressWindow]>([])
        let coordinator = GIFExportCoordinator(
            exportHandler: { _, targetURL, _, progress in
                if oldProgress.get() == nil {
                    oldProgress.update { $0 = progress }
                }
                return GIFExportResult(url: targetURL, frameCount: 1)
            },
            progressWindowFactory: {
                let window = FakeGIFProgressWindow()
                presenters.update { $0.append(window) }
                return window
            }
        )
        coordinator.sourceDurationProvider = { _ in 2 }
        coordinator.panelRunner = { _, completion in
            completion(root.appendingPathComponent("out-\(presenters.get().count).gif"))
        }
        coordinator.exportLastRecording(from: sourceURL)
        await coordinator.waitForCurrentExport()

        let secondStarted = GIFStartSignal()
        coordinator.exportHandler = { _, _, _, _ in
            secondStarted.signal()
            while !Task.isCancelled { await Task.yield() }
            throw CancellationError()
        }
        coordinator.exportLastRecording(from: sourceURL)
        await secondStarted.wait()
        #expect(presenters.get().count == 2)
        oldProgress.get()?(0.99)
        for _ in 0 ..< 20 { await Task.yield() }
        #expect(presenters.get()[1].updateCount == 0)
        coordinator.cancelExport()
        await coordinator.waitForCurrentExport()
    }

    @Test("Menu bar Recording & Export submenu exposes GIF export entries with safe states after menu.update")
    func statusBarGIFMenuItems() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        var canExportLast = false
        var isExporting = false
        var recording = false
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: true,
                hasActiveSession: false,
                isRecordingActive: recording,
                canExportLastRecordingGIF: canExportLast,
                isGIFExporting: isExporting
            )
        }
        controller.refreshMenu()
        let menu = try #require(controller.statusItem.menu)
        let parent = try #require(menu.items.first { $0.title == L10n.tr("menu.recordingExport") })
        let submenu = try #require(parent.submenu)
        let lastItem = try #require(submenu.items.first { $0.title == L10n.tr("menu.exportLastRecordingGIF") })
        let chooseItem = try #require(submenu.items.first { $0.title == L10n.tr("menu.chooseVideoForGIF") })
        menu.update()
        submenu.update()
        #expect(!lastItem.isEnabled && chooseItem.isEnabled)

        var lastCalls = 0
        var chooseCalls = 0
        controller.onExportLastRecordingGIF = { lastCalls += 1 }
        controller.onChooseVideoForGIF = { chooseCalls += 1 }
        canExportLast = true
        controller.refreshMenu()
        submenu.update()
        #expect(lastItem.isEnabled)
        if let action = lastItem.action { #expect(NSApp.sendAction(action, to: lastItem.target, from: lastItem)) }
        if let action = chooseItem.action { #expect(NSApp.sendAction(action, to: chooseItem.target, from: chooseItem)) }
        #expect(lastCalls == 1 && chooseCalls == 1)

        isExporting = true
        controller.refreshMenu()
        submenu.update()
        #expect(!lastItem.isEnabled && !chooseItem.isEnabled)
        isExporting = false
        recording = true
        controller.refreshMenu()
        submenu.update()
        #expect(!lastItem.isEnabled && !chooseItem.isEnabled)
    }
}
