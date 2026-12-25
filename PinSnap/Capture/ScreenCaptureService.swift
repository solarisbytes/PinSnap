import CoreGraphics
import ScreenCaptureKit

enum ScreenCaptureError: Error {
    case displayNotFound
}

protocol ScreenCapturing: Sendable {
    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage

    /// Captures only a local selection on a display; the default implementation falls back to full-screen capture plus
    /// cropping, while production uses sourceRect directly.
    func captureRegion(
        displayID: CGDirectDisplayID,
        localSelectionRect: CGRect,
        screenSize: CGSize,
        screenPixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage
}

extension ScreenCapturing {
    func captureFullScreen(displayID: CGDirectDisplayID, pixelSize: CGSize) async throws -> CGImage {
        try await captureFullScreen(displayID: displayID, pixelSize: pixelSize, excludingWindowNumbers: [])
    }

    func captureRegion(
        displayID: CGDirectDisplayID,
        localSelectionRect: CGRect,
        screenSize: CGSize,
        screenPixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage {
        let fullImage = try await captureFullScreen(
            displayID: displayID,
            pixelSize: screenPixelSize,
            excludingWindowNumbers: excludingWindowNumbers
        )
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localSelectionRect,
            screenSize: screenSize,
            imagePixelSize: CGSize(width: fullImage.width, height: fullImage.height)
        )
        return RenderEngine.renderCrop(image: fullImage, pixelRect: pixelRect) ?? fullImage
    }
}

private actor ScreenCaptureFilterCache {
    struct Entry {
        let displayID: CGDirectDisplayID
        let excludedWindowNumbers: Set<Int>
        let filter: SCContentFilter
        let createdAt: ContinuousClock.Instant
    }

    private var entry: Entry?
    private let ttl: Duration = .milliseconds(1500)

    func captureImage(
        displayID: CGDirectDisplayID,
        excludingWindowNumbers: Set<Int>,
        width: Int,
        height: Int,
        sourceRect: CGRect
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let configuration = makeStreamConfiguration(width: width, height: height, sourceRect: sourceRect)
        if let cached = validEntry(for: displayID, excluding: excludingWindowNumbers) {
            do {
                return try await SCScreenshotManager.captureImage(
                    contentFilter: cached.filter,
                    configuration: configuration
                )
            } catch {
                guard Self.shouldRetryAfterCachedCaptureError(error) else {
                    throw CancellationError()
                }
                entry = nil
            }
        }
        try Task.checkCancellation()
        let freshFilter = try await makeContentFilter(
            displayID: displayID,
            excludingWindowNumbers: excludingWindowNumbers
        )
        try Task.checkCancellation()
        return try await SCScreenshotManager.captureImage(contentFilter: freshFilter, configuration: configuration)
    }

    nonisolated static func shouldRetryAfterCachedCaptureError(_ error: Error) -> Bool {
        !(error is CancellationError) && !Task.isCancelled
    }

    private func validEntry(for displayID: CGDirectDisplayID, excluding windowNumbers: Set<Int>) -> Entry? {
        guard let entry,
              entry.displayID == displayID,
              entry.excludedWindowNumbers == windowNumbers,
              entry.createdAt.duration(to: .now) <= ttl
        else {
            return nil
        }
        return entry
    }

    private func makeContentFilter(
        displayID: CGDirectDisplayID,
        excludingWindowNumbers: Set<Int>
    ) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayNotFound
        }
        let excludedWindows = content.windows.filter {
            excludingWindowNumbers.contains(Int($0.windowID))
        }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        // Cache only when all windows to exclude are present in the snapshot, so newly created border or hint windows
        // are not missed.
        if excludedWindows.count == excludingWindowNumbers.count {
            entry = Entry(
                displayID: displayID,
                excludedWindowNumbers: excludingWindowNumbers,
                filter: filter,
                createdAt: .now
            )
        }
        return filter
    }

    private func makeStreamConfiguration(
        width: Int,
        height: Int,
        sourceRect: CGRect
    ) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.sourceRect = sourceRect
        configuration.width = max(1, width)
        configuration.height = max(1, height)
        configuration.scalesToFit = true
        return configuration
    }
}

/// Uses ScreenCaptureKit for single-frame capture of a display or local selection, without continuous streaming.
/// Short-lived cache of `SCContentFilter` (validated by display and excluded window set) to reduce IPC latency from
/// per-frame `SCShareableContent` calls during scroll capture.
struct ScreenCaptureService: ScreenCapturing {
    private let filterCache = ScreenCaptureFilterCache()

    static func shouldRetryAfterCachedCaptureError(_ error: Error) -> Bool {
        ScreenCaptureFilterCache.shouldRetryAfterCachedCaptureError(error)
    }

    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int] = []
    ) async throws -> CGImage {
        try await filterCache.captureImage(
            displayID: displayID,
            excludingWindowNumbers: Set(excludingWindowNumbers.filter { $0 > 0 }),
            width: Int(pixelSize.width.rounded()),
            height: Int(pixelSize.height.rounded()),
            sourceRect: .zero
        )
    }

    func captureRegion(
        displayID: CGDirectDisplayID,
        localSelectionRect: CGRect,
        screenSize: CGSize,
        screenPixelSize: CGSize,
        excludingWindowNumbers: [Int] = []
    ) async throws -> CGImage {
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localSelectionRect,
            screenSize: screenSize,
            imagePixelSize: screenPixelSize
        )
        // Derive display-local sourceRect from the pixel-aligned pixelRect to keep 1:1 alignment with the first frame
        // crop without stretching.
        let scaleX = screenSize.width > 0 ? screenPixelSize.width / screenSize.width : 1
        let scaleY = screenSize.height > 0 ? screenPixelSize.height / screenSize.height : 1
        let sourceRect: CGRect = if scaleX > 0, scaleY > 0, pixelRect.width >= 1, pixelRect.height >= 1 {
            CGRect(
                x: pixelRect.minX / scaleX,
                y: pixelRect.minY / scaleY,
                width: pixelRect.width / scaleX,
                height: pixelRect.height / scaleY
            )
        } else {
            CoordinateConverter.displayLocalTopLeftRect(
                fromLocalAppKit: localSelectionRect,
                screenSize: screenSize
            )
        }
        return try await filterCache.captureImage(
            displayID: displayID,
            excludingWindowNumbers: Set(excludingWindowNumbers.filter { $0 > 0 }),
            width: max(1, Int(pixelRect.width.rounded())),
            height: max(1, Int(pixelRect.height.rounded())),
            sourceRect: sourceRect
        )
    }
}
