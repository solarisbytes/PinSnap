import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
@testable import PinSnap
import Testing

private enum GIFExportTestError: Error {
    case expectedFailure
}

struct GIFExportEncoderTests {
    @Test("Real MP4 transcodes to a multi-frame looping GIF and never deletes its source")
    func transcodeRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        let outputDir = root.appendingPathComponent("output", isDirectory: true)
        let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceURL = sourceDir.appendingPathComponent("input.mp4")
        let targetURL = outputDir.appendingPathComponent("output.gif")
        try await makeMP4(at: sourceURL, frameCount: 15, width: 320, height: 180)

        var options = GIFExportOptions(maximumWidth: 160)
        options.duration = 0.5
        let progressValues = TestLockBox<[Double]>([])
        let result = try await GIFExportEncoder.export(
            from: sourceURL,
            to: targetURL,
            options: options,
            stagingDirectoryURL: stagingDir,
            progress: { value in progressValues.update { $0.append(value) } }
        )
        #expect(result.frameCount >= 3)
        #expect(FileManager.default.fileExists(atPath: sourceURL.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: stagingDir.path).isEmpty)
        #expect(!progressValues.get().isEmpty)

        let data = try Data(contentsOf: targetURL)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(source) == result.frameCount)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 160)
        let properties = try #require(CGImageSourceCopyProperties(source, nil) as? [String: Any])
        let gifProperties = try #require(properties[kCGImagePropertyGIFDictionary as String] as? [String: Any])
        #expect((gifProperties[kCGImagePropertyGIFLoopCount as String] as? NSNumber)?.intValue == 0)
        let frameProperties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let frameGIF = try #require(frameProperties[kCGImagePropertyGIFDictionary as String] as? [String: Any])
        #expect(((frameGIF[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue ?? 0) > 0)
        #expect(((frameGIF[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue ?? 0) > 0)

        let segmentURL = outputDir.appendingPathComponent("segment.gif")
        let segmentOptions = GIFExportOptions(startTime: 0.1, duration: 0.2)
        let segment = try await GIFExportEncoder.export(
            from: sourceURL,
            to: segmentURL,
            options: segmentOptions,
            stagingDirectoryURL: stagingDir
        )
        #expect(segment.frameCount >= 2)
        #expect(try abs(gifDelaySum(in: segmentURL) - 0.2) < 0.03)
    }

    @Test("Rotated MP4 uses its display orientation and same-file destination is rejected")
    func rotatedSourceAndSameFileGuard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("rotated.mp4")
        let targetURL = root.appendingPathComponent("rotated.gif")
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 160, ty: 0)
        try await makeMP4(at: sourceURL, frameCount: 10, width: 320, height: 160, transform: rotation)

        let result = try await GIFExportEncoder.export(
            from: sourceURL,
            to: targetURL,
            options: GIFExportOptions(maximumWidth: 160, duration: 0.3),
            stagingDirectoryURL: root.appendingPathComponent("staging")
        )
        let imageSource = try #require(CGImageSourceCreateWithURL(targetURL as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        #expect(result.frameCount >= 2)
        #expect(image.width == 160 && image.height == 320)

        let originalSource = try Data(contentsOf: sourceURL)
        do {
            _ = try await GIFExportEncoder.export(
                from: sourceURL,
                to: sourceURL,
                options: GIFExportOptions(duration: 0.2),
                stagingDirectoryURL: root.appendingPathComponent("staging")
            )
            Issue.record("Same source/destination unexpectedly succeeded")
        } catch let error as GIFExportError {
            #expect(error == .invalidDestination)
        }
        let symlinkURL = root.appendingPathComponent("rotated-link.mp4")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: sourceURL)
        do {
            _ = try await GIFExportEncoder.export(
                from: sourceURL,
                to: symlinkURL,
                options: GIFExportOptions(duration: 0.2),
                stagingDirectoryURL: root.appendingPathComponent("staging")
            )
            Issue.record("Symlink destination pointing at source unexpectedly succeeded")
        } catch let error as GIFExportError {
            #expect(error == .invalidDestination)
        }
        #expect(try Data(contentsOf: sourceURL) == originalSource)
    }

    @Test("Commit failure happens before 100% progress and preserves existing destination")
    func commitFailureProgressOrder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.mp4")
        let targetURL = root.appendingPathComponent("existing.gif")
        try await makeMP4(at: sourceURL, frameCount: 10, width: 64, height: 48)
        try Data("old".utf8).write(to: targetURL)
        let progressValues = TestLockBox<[Double]>([])
        let failing = GIFExportFileLifecycle.CommitOperations(
            atomicDataWrite: { _, _ in throw GIFExportTestError.expectedFailure }
        )
        do {
            _ = try await GIFExportEncoder.export(
                from: sourceURL,
                to: targetURL,
                options: GIFExportOptions(maximumWidth: 160, duration: 0.3),
                stagingDirectoryURL: root.appendingPathComponent("staging"),
                commitOperations: failing,
                progress: { value in progressValues.update { $0.append(value) } }
            )
            Issue.record("Injected commit failure unexpectedly succeeded")
        } catch {
            #expect(!(error is CancellationError))
        }
        #expect(progressValues.get().allSatisfy { $0 < 1 })
        #expect(try Data(contentsOf: targetURL) == Data("old".utf8))
    }

    @Test("Corrupt source and pre-cancelled export never modify an existing target or leak staging")
    func failureAndCancellationPreserveTarget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let corruptURL = root.appendingPathComponent("corrupt.mp4")
        let targetURL = root.appendingPathComponent("existing.gif")
        try Data("not a movie".utf8).write(to: corruptURL)
        try Data("original".utf8).write(to: targetURL)

        do {
            _ = try await GIFExportEncoder.export(
                from: corruptURL,
                to: targetURL,
                options: GIFExportOptions(duration: 1),
                stagingDirectoryURL: stagingDir
            )
            Issue.record("Corrupt input unexpectedly succeeded")
        } catch {}
        #expect(try Data(contentsOf: targetURL) == Data("original".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: stagingDir.path).isEmpty)

        let validURL = root.appendingPathComponent("valid.mp4")
        try await makeMP4(at: validURL, frameCount: 10, width: 64, height: 48)
        let cancelledTask = Task {
            try await GIFExportEncoder.export(
                from: validURL,
                to: targetURL,
                options: GIFExportOptions(duration: 1),
                stagingDirectoryURL: stagingDir
            )
        }
        cancelledTask.cancel()
        do {
            _ = try await cancelledTask.value
            Issue.record("Cancelled export unexpectedly succeeded")
        } catch is CancellationError {}
        #expect(try Data(contentsOf: targetURL) == Data("original".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: stagingDir.path).isEmpty)
    }

    private func makeMP4(
        at url: URL,
        frameCount: Int,
        width: Int,
        height: Int,
        transform: CGAffineTransform = .identity
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< frameCount {
            let sample = try makeSample(
                pts: CMTime(value: CMTimeValue(index), timescale: 30),
                width: width,
                height: height,
                gray: UInt8(30 + index * 12)
            )
            while !input.isReadyForMoreMediaData {
                await Task.yield()
            }
            #expect(input.append(sample))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frameCount), timescale: 30))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? GIFExportTestError.expectedFailure }
    }

    private func makeSample(pts: CMTime, width: Int, height: Int, gray: UInt8) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer else { throw GIFExportTestError.expectedFailure }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, Int32(gray), CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDescription
        ) == noErr, let formatDescription else { throw GIFExportTestError.expectedFailure }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else { throw GIFExportTestError.expectedFailure }
        return sampleBuffer
    }
}

private func gifDelaySum(in url: URL) throws -> Double {
    let data = try Data(contentsOf: url)
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    var sum = 0.0
    for index in 0 ..< CGImageSourceGetCount(source) {
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any])
        let gif = try #require(props[kCGImagePropertyGIFDictionary as String] as? [String: Any])
        sum += (gif[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue ?? 0
    }
    return sum
}
