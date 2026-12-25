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

    /// 仅截取显示器上的局部选区；默认实现回退为整屏截图后裁剪，生产实现使用 sourceRect 直接采集。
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

/// 使用 ScreenCaptureKit 单帧截取指定显示器或局部选区，不做持续流式采集。
struct ScreenCaptureService: ScreenCapturing {
    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int] = []
    ) async throws -> CGImage {
        let (filter, configuration) = try await makeConfiguration(
            displayID: displayID,
            excludingWindowNumbers: excludingWindowNumbers,
            width: Int(pixelSize.width.rounded()),
            height: Int(pixelSize.height.rounded())
        )
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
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
        // 由已整像素对齐的 pixelRect 反推 display-local sourceRect，确保与首帧裁剪 1:1 对齐且不拉伸。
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
        let (filter, configuration) = try await makeConfiguration(
            displayID: displayID,
            excludingWindowNumbers: excludingWindowNumbers,
            width: max(1, Int(pixelRect.width.rounded())),
            height: max(1, Int(pixelRect.height.rounded())),
            sourceRect: sourceRect
        )
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private func makeConfiguration(
        displayID: CGDirectDisplayID,
        excludingWindowNumbers: [Int],
        width: Int,
        height: Int,
        sourceRect: CGRect = .zero
    ) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayNotFound
        }
        let excludedWindows = content.windows.filter {
            excludingWindowNumbers.contains(Int($0.windowID))
        }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.sourceRect = sourceRect
        configuration.width = max(1, width)
        configuration.height = max(1, height)
        configuration.scalesToFit = true
        return (filter, configuration)
    }
}
