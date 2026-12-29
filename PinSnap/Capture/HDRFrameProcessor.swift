import CoreGraphics
import CoreImage
import Foundation

enum HDRFrameError: Error {
    case unsupportedOS
    case invalidHeadroom
    case toneMapFilterUnavailable
    case toneMapFailed
    case cropFailed
}

enum HDRFrameProcessor {
    /// Conservative HDR validation: finite contentHeadroom > 1 on an extended-range RGB color space that is not
    /// ITU-R 2100. Headroom 0/unknown is never guessed; callers fall back to native SDR capture.
    nonisolated static func validatedSourceHeadroom(for image: CGImage) -> Float? {
        guard #available(macOS 15.0, *),
              let colorSpace = image.colorSpace,
              colorSpace.model == .rgb,
              CGColorSpaceUsesExtendedRange(colorSpace),
              !CGColorSpaceUsesITUR_2100TF(colorSpace)
        else { return nil }
        let headroom = image.contentHeadroom
        guard headroom.isFinite, headroom > 1.0 else { return nil }
        return headroom
    }

    nonisolated static func sourceColorSpaceSummary(for image: CGImage, headroom: Float) -> String {
        guard let colorSpace = image.colorSpace else {
            return "cs=nil bpc=\(image.bitsPerComponent) hr=\(headroom)"
        }
        let name = colorSpace.name.map { $0 as String } ?? "unnamed"
        let extended = CGColorSpaceUsesExtendedRange(colorSpace)
        let itu2100 = CGColorSpaceUsesITUR_2100TF(colorSpace)
        return "cs=\(name) ext=\(extended) itu2100=\(itu2100) bpc=\(image.bitsPerComponent) hr=\(headroom)"
    }

    /// Tone maps an HDR frame to a fresh, independent 8-bit sRGB image using CIToneMapHeadroom.
    /// Creates and configures CIFilter locally inside this synchronous function so no non-Sendable filter crosses
    /// concurrency domains.
    nonisolated static func makeToneMappedSDRImage(
        from hdrImage: CGImage,
        sourceHeadroom: Float,
        filterName: String = "CIToneMapHeadroom"
    ) throws -> CGImage {
        guard #available(macOS 15.0, *) else { throw HDRFrameError.unsupportedOS }
        guard sourceHeadroom.isFinite, sourceHeadroom > 1 else { throw HDRFrameError.invalidHeadroom }
        try Task.checkCancellation()
        guard let filter = CIFilter(name: filterName) else {
            throw HDRFrameError.toneMapFilterUnavailable
        }
        filter.setValue(CIImage(cgImage: hdrImage), forKey: "inputImage")
        filter.setValue(NSNumber(value: sourceHeadroom), forKey: "inputSourceHeadroom")
        filter.setValue(NSNumber(value: 1.0), forKey: "inputTargetHeadroom")
        guard let output = filter.outputImage else { throw HDRFrameError.toneMapFailed }
        let extent = output.extent
        guard extent.origin.x == 0, extent.origin.y == 0,
              Int(extent.width.rounded()) == hdrImage.width,
              Int(extent.height.rounded()) == hdrImage.height,
              let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            throw HDRFrameError.toneMapFailed
        }
        let ciContext = CIContext(options: [.workingFormat: CIFormat.RGBAh])
        guard let rendered = ciContext.createCGImage(output, from: extent, format: .RGBA8, colorSpace: srgb),
              rendered.bitsPerComponent == 8,
              !rendered.bitmapInfo.contains(.floatComponents),
              rendered.width == hdrImage.width,
              rendered.height == hdrImage.height
        else {
            throw HDRFrameError.toneMapFailed
        }
        // Copy into a fresh 8-bit sRGB bitmap context so the returned CGImage owns an independent pixel buffer and
        // carries a plain sRGB color space with SDR headroom.
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: rendered.width,
            height: rendered.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: bitmapInfo | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw HDRFrameError.toneMapFailed
        }
        context.draw(rendered, in: CGRect(x: 0, y: 0, width: rendered.width, height: rendered.height))
        guard let sdrImage = context.makeImage(),
              sdrImage.bitsPerComponent == 8,
              !sdrImage.bitmapInfo.contains(.floatComponents)
        else {
            throw HDRFrameError.toneMapFailed
        }
        try Task.checkCancellation()
        return sdrImage
    }

    /// Redraws the requested pixel crop into an independent 16-bit float buffer in the source extended RGB color
    /// space and re-attaches sourceHeadroom (drawing into a 16F context resets contentHeadroom to 0). Never returns a
    /// bare `cropping(to:)` slice. Returns nil rather than shipping HDR pixels that lost headroom metadata.
    nonisolated static func cropHDRImage(
        _ hdrImage: CGImage,
        pixelRect: CGRect,
        sourceHeadroom: Float
    ) -> CGImage? {
        guard #available(macOS 15.0, *), sourceHeadroom.isFinite, sourceHeadroom > 1,
              !Task.isCancelled else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: hdrImage.width, height: hdrImage.height)
        let target = pixelRect.standardized.intersection(bounds).integral
        guard !target.isNull, target.width >= 1, target.height >= 1,
              let subImage = hdrImage.cropping(to: target)
        else { return nil }

        let colorSpace: CGColorSpace
        if let sourceSpace = hdrImage.colorSpace, sourceSpace.model == .rgb {
            colorSpace = sourceSpace
        } else if let fallback = CGColorSpace(name: CGColorSpace.extendedSRGB) {
            colorSpace = fallback
        } else {
            return nil
        }
        let width = Int(target.width)
        let height = Int(target.height)
        let bitmapInfo = CGBitmapInfo.floatComponents.rawValue
            | CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 16,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        context.draw(subImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let rawCropped = context.makeImage(), !Task.isCancelled,
              let retagged = CGImageCreateCopyWithContentHeadroom(sourceHeadroom, rawCropped),
              retagged.width == width,
              retagged.height == height,
              retagged.bitsPerComponent == 16
        else { return nil }
        let tolerance = max(0.001, sourceHeadroom * 1e-4)
        guard abs(retagged.contentHeadroom - sourceHeadroom) <= tolerance else { return nil }
        return retagged
    }
}
