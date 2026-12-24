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
}

extension ScreenCapturing {
    func captureFullScreen(displayID: CGDirectDisplayID, pixelSize: CGSize) async throws -> CGImage {
        try await captureFullScreen(displayID: displayID, pixelSize: pixelSize, excludingWindowNumbers: [])
    }
}

/// 使用 ScreenCaptureKit 单帧截取指定显示器，不做持续流式采集。
struct ScreenCaptureService: ScreenCapturing {
    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int] = []
    ) async throws -> CGImage {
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
        configuration.width = Int(pixelSize.width.rounded())
        configuration.height = Int(pixelSize.height.rounded())
        configuration.scalesToFit = true

        return try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
    }
}
