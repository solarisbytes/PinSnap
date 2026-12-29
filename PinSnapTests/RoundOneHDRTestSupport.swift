import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

final class R1LockBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    func get() -> Value { lock.withLock { stored } }

    func update<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&stored) } }
}

final class R1SemaphoreGate: @unchecked Sendable {
    private let startedFlag = R1LockBox(false)
    private let releaseSemaphore = DispatchSemaphore(value: 0)

    func markStarted() { startedFlag.update { $0 = true } }

    func hasStarted() -> Bool { startedFlag.get() }

    func waitUntilReleased() {
        _ = releaseSemaphore.wait(timeout: .now() + 5)
    }

    func release() { releaseSemaphore.signal() }
}

actor R1Signal {
    private var signaled = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation in
            if signaled {
                continuation.resume()
            } else {
                continuations.append(continuation)
            }
        }
    }

    func signal() {
        signaled = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

struct R1HDRManagerFixture {
    let manager: CaptureManager
    let board: NSPasteboard
    let tempStore: TempScreenshotFileStore
    let defaults: UserDefaults
    let suite: String
    let tempDirectory: URL
}

@MainActor
func makeR1HDRFixture(width: Int = 120, height: Int = 80) throws -> R1HDRManagerFixture {
    let suite = "PinSnapTests.R1HDR.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let capturePrefs = CapturePreferencesStore(defaults: defaults)
    var capturePrefValue = capturePrefs.load()
    capturePrefValue.hdrCaptureEnabled = true
    capturePrefs.save(capturePrefValue)

    let board = NSPasteboard(name: .init("PinSnapTests.R1HDRBoard.\(UUID().uuidString)"))
    let tempDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PinSnapR1Temp-\(UUID().uuidString)", isDirectory: true)
    let tempStore = TempScreenshotFileStore(directoryURL: tempDirectory, maxRetainedFiles: 10)
    let pasteboardService = PasteboardService(pasteboard: board, tempFileStore: tempStore)
    let imageSaveService = try makeR1SaveService(defaults: defaults, tempDirectory: tempDirectory)

    let sdr = try HDRTestFixtures.makeSDRImage(width: width, height: height, gray: 0.4)
    let hdr = try HDRTestFixtures.makeExtendedHDRImage(
        width: width, height: height, colorSpaceName: CGColorSpace.extendedSRGB, headroom: 2.5
    )
    let manager = CaptureManager(
        permissionService: HDRTestPermission(),
        screenCaptureService: HDRScriptedCapture(sdrImage: sdr),
        pasteboardService: pasteboardService,
        pinManager: PinManager(),
        imageSaveService: imageSaveService,
        preferencesStore: capturePrefs
    )
    manager.ordersOverlayFront = false
    manager.hdrRuntimeEligibilityOverride = true
    manager.presentSession(
        screenFrame: CGRect(x: 0, y: 0, width: width, height: height),
        image: sdr,
        windowCandidates: [],
        capturedHDRFrames: [7: CapturedFrame(hdrImage: hdr, sdrImage: sdr, sourceHeadroom: 2.5)],
        hdrCaptureMode: .hdrRequested
    )
    manager.activeSession?.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 30)
    return R1HDRManagerFixture(
        manager: manager, board: board, tempStore: tempStore,
        defaults: defaults, suite: suite, tempDirectory: tempDirectory
    )
}

@MainActor
private func makeR1SaveService(defaults: UserDefaults, tempDirectory: URL) throws -> ImageSaveService {
    let saveDir = tempDirectory.appendingPathComponent("Saves", isDirectory: true)
    try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
    let saveStore = SavePreferencesStore(
        defaults: defaults,
        bookmarkCreator: { _ in Data([1, 2, 3]) },
        bookmarkResolver: { _ in (saveDir, false) },
        accessStarter: { _ in true },
        accessStopper: { _ in }
    )
    var savePrefs = saveStore.load()
    savePrefs.preferHDRHEIC = true
    savePrefs.defaultFormat = .heic
    saveStore.save(savePrefs)
    defaults.set(Data([1, 2, 3]), forKey: "save.defaultDirectoryBookmark")
    return ImageSaveService(defaults: defaults, savePreferencesStore: saveStore)
}

@MainActor
func cleanupR1HDRFixture(_ fixture: R1HDRManagerFixture) {
    fixture.manager.activeSession?.finish(reason: .cancel)
    fixture.tempStore.cleanupAll()
    try? FileManager.default.removeItem(at: fixture.tempDirectory)
    fixture.defaults.removePersistentDomain(forName: fixture.suite)
    fixture.board.releaseGlobally()
}

func decodeR1HEIC(_ data: Data) throws -> CGImage {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
}

func meanR1Red(_ image: CGImage) throws -> Double {
    let values = try HDRTestFixtures.readGray8Pixels(image)
    let reds = stride(from: 0, to: values.count, by: 4).map { Double(values[$0]) }
    return reds.reduce(0, +) / Double(max(1, reds.count))
}

@MainActor
func waitForR1MainActor(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        await Task.yield()
    }
    return true
}

func r1ImageFileLeftovers(in directory: URL) -> [String] {
    let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return entries.filter { $0.hasSuffix(".heic") || $0.hasSuffix(".png") }
}

@MainActor
struct R1QuickSlotContext {
    let service: ImageSaveService
    let defaults: UserDefaults
    let directory: URL
    let suite: String
}

@MainActor
func makeR1QuickSlotService() throws -> R1QuickSlotContext {
    let suite = "PinSnapTests.R1QuickSlot.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("R1QuickSlot-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let store = SavePreferencesStore(
        defaults: defaults,
        bookmarkCreator: { _ in Data("bookmark".utf8) },
        bookmarkResolver: { _ in (directory, false) },
        accessStarter: { _ in true },
        accessStopper: { _ in }
    )
    try store.saveDefaultDirectoryBookmark(for: directory)
    var prefs = SavePreferences.default
    prefs.autoSaveEnabled = true
    prefs.fileNameTemplate = "slot_{counter}"
    store.save(prefs)
    return R1QuickSlotContext(
        service: ImageSaveService(defaults: defaults, savePreferencesStore: store),
        defaults: defaults, directory: directory, suite: suite
    )
}
