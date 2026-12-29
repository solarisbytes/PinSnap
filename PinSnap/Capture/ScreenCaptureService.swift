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

    /// Captures a full-display frame for HDR-capable callers. Default implementation returns SDR-only so existing
    /// test doubles and scroll capture mocks compile and behave unchanged.
    func captureFullFrame(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int],
        hdrPreset: HDRStreamPreset
    ) async throws -> CapturedFrame
}

extension ScreenCapturing {
    func captureFullFrame(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int],
        hdrPreset _: HDRStreamPreset
    ) async throws -> CapturedFrame {
        let image = try await captureFullScreen(
            displayID: displayID,
            pixelSize: pixelSize,
            excludingWindowNumbers: excludingWindowNumbers
        )
        return .sdrOnly(image)
    }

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

private enum ScreenStreamConfigurationSpec: Sendable {
    case sdr(width: Int, height: Int, sourceRect: CGRect)
    case hdr(HDRStreamConfigurationValues)

    func makeConfiguration() -> SCStreamConfiguration {
        switch self {
        case let .sdr(width, height, sourceRect):
            return ScreenCaptureFilterCache.makeStreamConfiguration(
                width: width,
                height: height,
                sourceRect: sourceRect
            )
        case let .hdr(values):
            if #available(macOS 15.0, *) {
                return values.makeStreamConfiguration()
            }
            return ScreenCaptureFilterCache.makeStreamConfiguration(
                width: values.width,
                height: values.height,
                sourceRect: values.sourceRect
            )
        }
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
        spec: ScreenStreamConfigurationSpec
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let configuration = spec.makeConfiguration()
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

    fileprivate nonisolated static func makeStreamConfiguration(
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
            spec: .sdr(
                width: Int(pixelSize.width.rounded()),
                height: Int(pixelSize.height.rounded()),
                sourceRect: .zero
            )
        )
    }

    func captureFullFrame(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int] = [],
        hdrPreset: HDRStreamPreset = .localDisplay
    ) async throws -> CapturedFrame {
        guard #available(macOS 15.0, *),
              HDRCaptureEligibility.isSystemSupported(
                  osMajorVersion: HDRCaptureEligibility.currentOSMajorVersion,
                  isAppleSilicon: HDRCaptureEligibility.currentIsAppleSilicon
              )
        else {
            return try await .sdrOnly(captureFullScreen(
                displayID: displayID,
                pixelSize: pixelSize,
                excludingWindowNumbers: excludingWindowNumbers
            ))
        }
        let excluded = Set(excludingWindowNumbers.filter { $0 > 0 })
        let values = HDRStreamConfigurationValues.make(
            preset: hdrPreset,
            sourceRect: .zero,
            width: max(1, Int(pixelSize.width.rounded())),
            height: max(1, Int(pixelSize.height.rounded()))
        )
        let hdrCandidate: CGImage
        do {
            hdrCandidate = try await filterCache.captureImage(
                displayID: displayID,
                excludingWindowNumbers: excluded,
                spec: .hdr(values)
            )
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return try await fallbackSDRFrame(
                displayID: displayID,
                pixelSize: pixelSize,
                excludingWindowNumbers: excludingWindowNumbers
            )
        }
        try Task.checkCancellation()
        return try await finalizeHDRFrame(
            hdrCandidate: hdrCandidate,
            displayID: displayID,
            pixelSize: pixelSize,
            excludingWindowNumbers: excludingWindowNumbers
        )
    }

    private func finalizeHDRFrame(
        hdrCandidate: CGImage,
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CapturedFrame {
        guard let sourceHeadroom = HDRFrameProcessor.validatedSourceHeadroom(for: hdrCandidate),
              let derivedSDR = try? await deriveSDRCompanion(from: hdrCandidate, sourceHeadroom: sourceHeadroom)
        else {
            try Task.checkCancellation()
            return try await fallbackSDRFrame(
                displayID: displayID,
                pixelSize: pixelSize,
                excludingWindowNumbers: excludingWindowNumbers
            )
        }
        try Task.checkCancellation()
        return CapturedFrame(
            hdrImage: hdrCandidate,
            sdrImage: derivedSDR,
            sourceHeadroom: sourceHeadroom,
            sourceColorSpaceSummary: HDRFrameProcessor.sourceColorSpaceSummary(
                for: hdrCandidate,
                headroom: sourceHeadroom
            )
        )
    }

    private func fallbackSDRFrame(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CapturedFrame {
        let sdr = try await captureFullScreen(
            displayID: displayID,
            pixelSize: pixelSize,
            excludingWindowNumbers: excludingWindowNumbers
        )
        try Task.checkCancellation()
        return .sdrOnly(sdr)
    }

    private func deriveSDRCompanion(from hdrImage: CGImage, sourceHeadroom: Float) async throws -> CGImage? {
        let toneMapTask = Task.detached(priority: .userInitiated) {
            try HDRFrameProcessor.makeToneMappedSDRImage(from: hdrImage, sourceHeadroom: sourceHeadroom)
        }
        return try await withTaskCancellationHandler {
            let result = try? await toneMapTask.value
            if Task.isCancelled { throw CancellationError() }
            return result
        } onCancel: {
            toneMapTask.cancel()
        }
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
            spec: .sdr(
                width: max(1, Int(pixelRect.width.rounded())),
                height: max(1, Int(pixelRect.height.rounded())),
                sourceRect: sourceRect
            )
        )
    }
}
