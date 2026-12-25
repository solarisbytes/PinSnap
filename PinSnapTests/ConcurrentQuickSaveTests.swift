import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

private actor QuickSaveWriteGate {
    private var released = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func release() {
        released = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }

    func waitUntilReleased() async {
        if released { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }
}

private actor QuickSaveWriteRecorder {
    private var urls: [URL] = []

    func record(_ url: URL) {
        urls.append(url)
    }

    var count: Int { urls.count }
}

@MainActor
struct ConcurrentQuickSaveTests {
    private func makeImage() throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 32,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    private func waitForCount(_ recorder: QuickSaveWriteRecorder, atLeast expected: Int) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while true {
            if await recorder.count >= expected { return true }
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    private func makeConfiguredService(defaults: UserDefaults, dir: URL) throws -> ImageSaveService {
        let store = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { _ in Data("bookmark".utf8) },
            bookmarkResolver: { _ in (dir, false) },
            accessStarter: { _ in true },
            accessStopper: { _ in }
        )
        try store.saveDefaultDirectoryBookmark(for: dir)
        var prefs = SavePreferences.default
        prefs.autoSaveEnabled = true
        prefs.fileNameTemplate = "auto_{counter}"
        store.save(prefs)
        return ImageSaveService(defaults: defaults, savePreferencesStore: store)
    }

    @Test("Concurrent silent saves resolve unique paths serially without overwriting each other")
    func concurrentQuickSavesResolveDistinctURLs() async throws {
        let suiteName = "PinSnapTests.ConcurrentQuickSave.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-concurrent-save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = try makeConfiguredService(defaults: defaults, dir: dir)
        let gate = QuickSaveWriteGate()
        let recorder = QuickSaveWriteRecorder()
        service.quickSaveWriter = { _, url in
            await recorder.record(url)
            await gate.waitUntilReleased()
            try Data([1, 2, 3]).write(to: url, options: .atomic)
        }

        let firstImage = try makeImage()
        let secondImage = try makeImage()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let first = Task { await service.quickSaveAsync(firstImage, date: fixedDate) }
        #expect(await waitForCount(recorder, atLeast: 1))
        let second = Task { await service.quickSaveAsync(secondImage, date: fixedDate) }
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(await recorder.count == 1)

        await gate.release()
        let firstResult = await first.value
        let secondResult = await second.value
        guard case let .saved(firstURL) = firstResult,
              case let .saved(secondURL) = secondResult
        else {
            Issue.record("Expected both silent saves to succeed")
            return
        }
        #expect(firstURL != secondURL)
        #expect(Set([firstURL.lastPathComponent, secondURL.lastPathComponent]) == ["auto_1.png", "auto_2.png"])
        #expect(FileManager.default.fileExists(atPath: firstURL.path))
        #expect(FileManager.default.fileExists(atPath: secondURL.path))
        #expect(await recorder.count == 2)
    }
}
