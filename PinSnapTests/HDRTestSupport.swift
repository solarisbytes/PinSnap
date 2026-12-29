import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

enum HDRTestFixtures {
    nonisolated static let float16BitmapInfo = CGBitmapInfo.floatComponents.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
        | CGBitmapInfo.byteOrder16Little.rawValue

    nonisolated static func makeSDRImage(width: Int = 120, height: Int = 80, gray: CGFloat = 0.5) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.setFillColor(CGColor(colorSpace: space, components: [gray, gray, gray, 1]) ?? .init(
            gray: gray,
            alpha: 1
        ))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    /// Builds a 16-bit float extended-color-space image whose left half is HDR bright (red ~4.0) and right half is
    /// SDR dark (red ~0.2), optionally tagged with a contentHeadroom value on macOS 15+.
    nonisolated static func makeExtendedHDRImage(
        width: Int = 160,
        height: Int = 100,
        colorSpaceName: CFString = CGColorSpace.extendedDisplayP3,
        headroom: Float? = 2.5
    ) throws -> CGImage {
        guard #available(macOS 15.0, *) else { throw HDRTestError.unsupportedOS }
        let space = try #require(CGColorSpace(name: colorSpaceName))
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 16,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: float16BitmapInfo
        ))
        let bright = try #require(CGColor(colorSpace: space, components: [4.0, 3.0, 2.5, 1]))
        let dark = try #require(CGColor(colorSpace: space, components: [0.2, 0.25, 0.3, 1]))
        context.setFillColor(bright)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(dark)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let raw = try #require(context.makeImage())
        if let headroom {
            return try #require(CGImageCreateCopyWithContentHeadroom(headroom, raw))
        }
        return raw
    }

    nonisolated static func readFloatPixels(_ image: CGImage, space: CGColorSpace) throws -> [Float16] {
        var values = [Float16](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(values.withUnsafeMutableBytes { rawBuffer in
            CGContext(
                data: rawBuffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 16,
                bytesPerRow: image.width * 8,
                space: space,
                bitmapInfo: float16BitmapInfo
            )
        })
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return values
    }

    nonisolated static func redStats(in image: CGImage) throws -> (min: Float, max: Float) {
        let space = try #require(image.colorSpace)
        let pixels = try readFloatPixels(image, space: space)
        let reds = stride(from: 0, to: pixels.count, by: 4).map { Float(pixels[$0]) }
        return try (#require(reds.min()), #require(reds.max()))
    }

    nonisolated static func readGray8Pixels(_ image: CGImage) throws -> [UInt8] {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var values = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(values.withUnsafeMutableBytes { rawBuffer in
            CGContext(
                data: rawBuffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        })
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return values
    }

    nonisolated static func sourceUTI(at url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceGetType(source) as String?
    }

    nonisolated static func hasISOGainMap(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              #available(macOS 15.0, *) else { return false }
        return CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
    }

    nonisolated static func hasISOAuxiliaryData(in data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              #available(macOS 15.0, *) else { return false }
        return CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
    }

    nonisolated static func providerByteCount(_ image: CGImage) -> Int {
        guard let provider = image.dataProvider, let data = provider.data else { return 0 }
        return CFDataGetLength(data)
    }
}

enum HDRTestError: Error {
    case unsupportedOS
    case simulatedFailure
}

@MainActor
final class HDRTestPermission: ScreenCapturePermissionProviding {
    var isGranted: Bool

    init(isGranted: Bool = true) {
        self.isGranted = isGranted
    }

    func requestAccess() -> Bool { isGranted }

    func openSystemSettings() -> Bool { true }
}

actor HDRScriptedCapture: ScreenCapturing {
    private let sdrImage: CGImage
    private let frameResult: CapturedFrame?
    private(set) var fullScreenCalls = 0
    private(set) var fullFrameCalls = 0

    init(sdrImage: CGImage, frameResult: CapturedFrame? = nil) {
        self.sdrImage = sdrImage
        self.frameResult = frameResult
    }

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        fullScreenCalls += 1
        return sdrImage
    }

    func captureFullFrame(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int],
        hdrPreset _: HDRStreamPreset
    ) async throws -> CapturedFrame {
        fullFrameCalls += 1
        if let frameResult { return frameResult }
        return .sdrOnly(sdrImage)
    }
}
