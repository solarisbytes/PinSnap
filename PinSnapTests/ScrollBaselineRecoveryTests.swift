import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

private actor RebaseSequenceCapture: ScreenCapturing {
    private let images: [Int: CGImage]
    private var failingCalls: Set<Int>
    private var callCount = 0

    init(images: [Int: CGImage], failingCalls: Set<Int>) {
        self.images = images
        self.failingCalls = failingCalls
    }

    func captureRegion(
        displayID _: CGDirectDisplayID,
        localSelectionRect _: CGRect,
        screenSize _: CGSize,
        screenPixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        callCount += 1
        if failingCalls.remove(callCount) != nil {
            throw NSError(domain: "ScrollBaselineRecoveryTests", code: 7)
        }
        guard let image = images[callCount] else {
            throw NSError(domain: "ScrollBaselineRecoveryTests", code: 8)
        }
        return image
    }

    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage {
        try await captureRegion(
            displayID: displayID,
            localSelectionRect: .zero,
            screenSize: .zero,
            screenPixelSize: pixelSize,
            excludingWindowNumbers: excludingWindowNumbers
        )
    }
}

@MainActor
struct ScrollBaselineRecoveryTests {
    @Test("noOverlap 后重建接续点采集失败时保持暂停且不谎报成功，重试后恢复")
    func baselineCaptureFailureKeepsPausedAndAllowsRetry() async throws {
        let width = 120
        let frameHeight = 160
        let initial = try makePatternedImage(width: width, height: frameHeight, startY: 0)
        let jumped = try makeNoiseImage(width: width, height: frameHeight)
        let baseline = try makePatternedImage(width: width, height: frameHeight, startY: 540)
        let next = try makePatternedImage(width: width, height: frameHeight, startY: 580)
        // 第 1 次常规采样返回 jumped；第 2 次（rebase 基线）失败；第 3 次重试基线、第 4 次拼接 next。
        let service = RebaseSequenceCapture(
            images: [1: jumped, 3: baseline, 4: next],
            failingCalls: [2]
        )
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.Rebase.\(UUID().uuidString)"))
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: service,
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: PinManager(),
            pollInterval: .milliseconds(10)
        )
        coordinator.showsCaptureUI = false
        var statuses: [String] = []
        coordinator.onStatusMessage = { statuses.append($0) }
        let frame = CGRect(x: 0, y: 0, width: width, height: frameHeight)
        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: frame,
            visibleFrame: frame,
            screenScale: 1,
            localSelectionRect: frame,
            globalSelectionRect: frame,
            initialCroppedImage: initial,
            exportStyle: .none
        )
        defer { coordinator.cancel() }

        coordinator.start(request: request, copyAsFileEnabled: false)
        #expect(await waitUntil { coordinator.needsBaselineReset })
        coordinator.resumeSampling()
        #expect(await waitUntil { coordinator.isPaused && coordinator.samplingTask == nil })
        #expect(coordinator.needsBaselineReset)
        #expect(!statuses.contains { $0.contains("已从当前画面重新接续") })

        coordinator.resumeSampling()
        #expect(await waitUntil { coordinator.lastStitchedHeight == 200 })
        #expect(!coordinator.needsBaselineReset)
        #expect(statuses.filter { $0.contains("已从当前画面重新接续") }.count == 1)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }

    private func makePatternedImage(width: Int, height: Int, startY: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let docY = row + startY
            for col in 0 ..< width {
                let idx = (row * width + col) * 4
                let wave = ((col * 5 + docY * 17) ^ (docY * 31)) & 0xFF
                pixels[idx] = UInt8((wave + docY * 7) & 0xFF)
                pixels[idx + 1] = UInt8((wave + docY * 13 + col) & 0xFF)
                pixels[idx + 2] = UInt8((wave + col * 11) & 0xFF)
            }
        }
        return try makeImage(pixels: &pixels, width: width, height: height)
    }

    private func makeNoiseImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in stride(from: 0, to: pixels.count, by: 4) {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let byte = UInt8(truncatingIfNeeded: state >> 32)
            pixels[index] = byte
            pixels[index + 1] = byte ^ 0xFF
            pixels[index + 2] = UInt8(truncatingIfNeeded: state >> 48)
            pixels[index + 3] = 255
        }
        return try makeImage(pixels: &pixels, width: width, height: height)
    }

    private func makeImage(
        pixels: inout [UInt8],
        width: Int,
        height: Int
    ) throws -> CGImage {
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }
}
