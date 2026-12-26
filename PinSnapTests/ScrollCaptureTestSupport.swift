import AppKit
import Foundation
@testable import PinSnap
import Testing

struct ScrollTestPasteboardBundle {
    let service: PasteboardService
    let pasteboard: NSPasteboard
    let store: TempScreenshotFileStore
}

@MainActor
struct IsolatedScrollImageSaveContext {
    let service: ImageSaveService
    private let defaults: UserDefaults
    private let suiteName: String

    init() throws {
        suiteName = "PinSnapTests.ScrollImageSave.\(UUID().uuidString)"
        defaults = try unwrapScrollRequired(UserDefaults(suiteName: suiteName))
        let store = SavePreferencesStore(defaults: defaults)
        var prefs = SavePreferences.default
        prefs.autoSaveEnabled = false
        store.save(prefs)
        service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
extension ScrollCaptureCoordinatorTests {
    func makeIsolatedImageSaveService() throws -> IsolatedScrollImageSaveContext {
        try IsolatedScrollImageSaveContext()
    }

    func makePasteboardService() -> ScrollTestPasteboardBundle {
        makeIsolatedScrollPasteboard()
    }
}

@MainActor
func makeIsolatedScrollPasteboard() -> ScrollTestPasteboardBundle {
    let pasteboard = NSPasteboard(name: .init("PinSnapTests.Scroll.\(UUID().uuidString)"))
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("PinSnapScrollTest-\(UUID().uuidString)", isDirectory: true)
    let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
    return ScrollTestPasteboardBundle(
        service: PasteboardService(pasteboard: pasteboard, tempFileStore: store),
        pasteboard: pasteboard,
        store: store
    )
}

/// Synchronous in-memory `ScrollFrameSource` mock. Retains its handler after `stop()` deliberately so tests can emit
/// late callbacks and verify that the coordinator's generation token drops them.
final class MockScrollFrameSource: ScrollFrameSource, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (PixelFrameView) -> Void)?
    private var onEvent: (@Sendable (ScrollFrameSourceEvent) -> Void)?
    private var startCountStorage = 0
    private var stopCountStorage = 0
    private var exclusionsHistory: [[Int]] = []
    var startError: Error?

    var startCount: Int { lock.withLock { startCountStorage } }
    var stopCount: Int { lock.withLock { stopCountStorage } }
    var updatedExclusions: [[Int]] { lock.withLock { exclusionsHistory } }

    func start(
        handler: @escaping @Sendable (PixelFrameView) -> Void,
        onEvent: @escaping @Sendable (ScrollFrameSourceEvent) -> Void
    ) async throws {
        if let startError { throw startError }
        lock.withLock {
            self.handler = handler
            self.onEvent = onEvent
            startCountStorage += 1
        }
    }

    func stop() {
        lock.withLock { stopCountStorage += 1 }
    }

    func updateExcludedWindowNumbers(_ windowNumbers: [Int]) {
        lock.withLock { exclusionsHistory.append(windowNumbers.sorted()) }
    }

    func emit(_ image: CGImage) {
        let current = lock.withLock { handler }
        if let current {
            withBGRAFrameView(from: image) { view in current(view) }
        }
    }

    func emitCustomPixelFormat(_ image: CGImage, format: OSType) {
        let current = lock.withLock { handler }
        withBGRAFrameView(from: image) { view in
            let custom = PixelFrameView(
                baseAddress: view.baseAddress,
                width: view.width,
                height: view.height,
                bytesPerRow: view.bytesPerRow,
                pixelFormat: format,
                colorSpace: view.colorSpace,
                timestamp: view.timestamp
            )
            current?(custom)
        }
    }

    func emitGap() {
        lock.withLock { onEvent }?(.gap)
    }

    func emitInterruption(_ reason: ScrollInterruptionReason) {
        lock.withLock { onEvent }?(.interrupted(reason))
    }
}

@MainActor
func waitForScrollCondition(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}

@MainActor
func makeScrollRequest(
    image: CGImage,
    screenScale: CGFloat = 1,
    exportStyle: ExportStyle = .none
) -> ScrollCaptureRequest {
    let frame = CGRect(x: 0, y: 0, width: max(image.width, 200), height: max(image.height, 200))
    return ScrollCaptureRequest(
        displayID: CGMainDisplayID(),
        screenFrame: frame,
        visibleFrame: frame,
        screenScale: screenScale,
        localSelectionRect: CGRect(x: 0, y: 0, width: image.width, height: image.height),
        globalSelectionRect: CGRect(x: 0, y: 0, width: image.width, height: image.height),
        initialCroppedImage: image,
        exportStyle: exportStyle
    )
}

/// Document pixel generator with textured rows and distinct row backgrounds (RGBA order for CGContext creation).
func makeScrollDocumentPixels(width: Int, height: Int, seedOffset: Int = 0) -> [UInt8] {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for row in 0 ..< height {
        let docY = row + seedOffset
        let band = (docY / 10) % 7
        let isLine = (docY % 12) < 5
        for col in 0 ..< width {
            let idx = (row * width + col) * 4
            if isLine {
                let wave = ((col * (3 + band) + docY * 17) ^ (docY * 31)) & 0xFF
                pixels[idx] = UInt8((wave + docY * 5 + band * 29) & 0xFF)
                pixels[idx + 1] = UInt8((wave + docY * 11 + col * 3) & 0xFF)
                pixels[idx + 2] = UInt8((wave + docY * 19 + band * 47) & 0xFF)
            } else {
                pixels[idx] = UInt8(220 + ((docY + col / 8) % 30))
                pixels[idx + 1] = UInt8(215 + ((docY * 3 + col / 6) % 35))
                pixels[idx + 2] = UInt8(210 + ((docY * 7 + col / 10) % 40))
            }
            pixels[idx + 3] = 255
        }
    }
    return pixels
}

func makeScrollImage(
    from rgba: [UInt8],
    width: Int,
    height: Int,
    colorSpace: CGColorSpace? = nil
) -> CGImage? {
    var copy = rgba
    let space = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    return copy.withUnsafeMutableBytes { raw in
        guard let context = CGContext(
            data: raw.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        return context.makeImage()
    }
}

func makeScrollFrameImage(
    docPixels: [UInt8],
    docWidth: Int,
    startY: Int,
    frameHeight: Int,
    fixedHeader: Int = 0,
    fixedFooter: Int = 0,
    colorSpace: CGColorSpace? = nil
) -> CGImage? {
    var frame = [UInt8](repeating: 255, count: docWidth * frameHeight * 4)
    let rowBytes = docWidth * 4
    for row in 0 ..< frameHeight {
        if row < fixedHeader {
            for col in 0 ..< docWidth {
                let idx = row * rowBytes + col * 4
                frame[idx] = UInt8((30 + row * 2) & 0xFF)
                frame[idx + 1] = UInt8((60 + (col % 40)) & 0xFF)
                frame[idx + 2] = 140
                frame[idx + 3] = 255
            }
        } else if row >= frameHeight - fixedFooter {
            let localY = row - (frameHeight - fixedFooter)
            for col in 0 ..< docWidth {
                let idx = row * rowBytes + col * 4
                frame[idx] = 180
                frame[idx + 1] = UInt8((40 + localY * 3) & 0xFF)
                frame[idx + 2] = UInt8((90 + (col % 30)) & 0xFF)
                frame[idx + 3] = 255
            }
        } else {
            let srcY = startY + row - fixedHeader
            let srcOffset = srcY * rowBytes
            let dstOffset = row * rowBytes
            frame[dstOffset ..< dstOffset + rowBytes] = docPixels[srcOffset ..< srcOffset + rowBytes]
        }
    }
    return makeScrollImage(from: frame, width: docWidth, height: frameHeight, colorSpace: colorSpace)
}

func makeNoiseScrollImage(width: Int, height: Int, seed: UInt64 = 0x9E37_79B9_7F4A_7C15) -> CGImage? {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    var state = seed
    for idx in stride(from: 0, to: pixels.count, by: 4) {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        let byte = UInt8(truncatingIfNeeded: state >> 32)
        pixels[idx] = byte
        pixels[idx + 1] = byte ^ 0xFF
        pixels[idx + 2] = UInt8(truncatingIfNeeded: state >> 48)
        pixels[idx + 3] = 255
    }
    return makeScrollImage(from: pixels, width: width, height: height)
}

/// Reads exported CGImage pixels in RGBA (using the image's own RGB color space to avoid unintended conversions).
func readRGBABytes(of image: CGImage) -> [UInt8] {
    let width = image.width
    let height = image.height
    var out = [UInt8](repeating: 0, count: width * height * 4)
    let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    out.withUnsafeMutableBytes { raw in
        guard let context = CGContext(
            data: raw.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: info
        ) else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return out
}

struct ScrollTestPixel: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8
}

func unwrapScrollRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw NSError(domain: "ScrollTestSupport", code: 1) }
    return value
}

func rgbaPixel(_ bytes: [UInt8], width: Int, col: Int, row: Int) -> ScrollTestPixel? {
    guard col >= 0, row >= 0, (row * width + col + 1) * 4 <= bytes.count else { return nil }
    let byteIndex = (row * width + col) * 4
    return ScrollTestPixel(
        red: bytes[byteIndex],
        green: bytes[byteIndex + 1],
        blue: bytes[byteIndex + 2],
        alpha: bytes[byteIndex + 3]
    )
}
