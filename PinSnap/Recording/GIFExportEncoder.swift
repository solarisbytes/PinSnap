import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct GIFExportResult: Equatable, Sendable {
    let url: URL
    let frameCount: Int
}

enum GIFExportEncoder {
    static func sourceDuration(for sourceURL: URL) async throws -> TimeInterval {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else { throw GIFExportError.invalidSourceDuration }
        return seconds
    }

    nonisolated static func export(
        from sourceURL: URL,
        to destinationURL: URL,
        options: GIFExportOptions,
        stagingDirectoryURL: URL? = nil,
        commitOperations: GIFExportFileLifecycle.CommitOperations = .live(),
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> GIFExportResult {
        try Task.checkCancellation()
        guard !GIFExportFileLifecycle.refersToSameFile(sourceURL, destinationURL) else {
            throw GIFExportError.invalidDestination
        }
        let asset = AVURLAsset(url: sourceURL)
        let durationValue = try await asset.load(.duration)
        let sourceDuration = CMTimeGetSeconds(durationValue)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw GIFExportError.noVideoTrack }
        let videoComposition = try await AVVideoComposition.videoComposition(withPropertiesOf: asset)
        try options.validateSourceRenderSize(videoComposition.renderSize)
        let range = try options.timeRange(sourceDuration: sourceDuration)
        try Task.checkCancellation()

        let stagingDirectory = stagingDirectoryURL
            ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("GIFExports", isDirectory: true)
        let task = Task.detached(priority: .userInitiated) {
            let session = GIFExportEncodingSession(
                asset: asset,
                tracks: tracks,
                videoComposition: videoComposition,
                destinationURL: destinationURL,
                stagingDirectoryURL: stagingDirectory,
                range: range,
                options: options,
                commitOperations: commitOperations,
                progress: progress
            )
            return try session.run()
        }

        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

/// Created and used entirely inside one detached task; no reader, context, or image crosses threads.
private final class GIFExportEncodingSession {
    private struct StreamState {
        var cursor: GIFSamplingCursor
        var pending: (image: CGImage, timestamp: TimeInterval)?
        var encodedCount = 0
        var lastReportedPercent = -1
    }

    private let asset: AVURLAsset
    private let tracks: [AVAssetTrack]
    private let videoComposition: AVVideoComposition
    private let destinationURL: URL
    private let stagingDirectoryURL: URL
    private let range: GIFExportTimeRange
    private let options: GIFExportOptions
    private let commitOperations: GIFExportFileLifecycle.CommitOperations
    private let progress: @Sendable (Double) -> Void
    private let context = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)

    init(
        asset: AVURLAsset,
        tracks: [AVAssetTrack],
        videoComposition: AVVideoComposition,
        destinationURL: URL,
        stagingDirectoryURL: URL,
        range: GIFExportTimeRange,
        options: GIFExportOptions,
        commitOperations: GIFExportFileLifecycle.CommitOperations,
        progress: @escaping @Sendable (Double) -> Void
    ) {
        self.asset = asset
        self.tracks = tracks
        self.videoComposition = videoComposition
        self.destinationURL = destinationURL
        self.stagingDirectoryURL = stagingDirectoryURL
        self.range = range
        self.options = options
        self.commitOperations = commitOperations
        self.progress = progress
    }

    func run() throws -> GIFExportResult {
        let stagingURL = try prepareStagingURL()
        defer { try? FileManager.default.removeItem(at: stagingURL) }
        let (reader, output) = try makeReader()
        let destination = try makeDestination(at: stagingURL)
        guard reader.startReading() else { throw GIFExportError.readerStartFailed }
        defer { if reader.status == .reading { reader.cancelReading() } }

        var state = StreamState(cursor: GIFSamplingCursor(
            startTime: range.start,
            endTime: range.end,
            framesPerSecond: options.framesPerSecond
        ))
        while try processNextSample(from: output, destination: destination, state: &state) {
            // Loop condition processes one bounded sample at a time.
        }
        try verifyReaderCompletion(reader)
        if let pending = state.pending {
            let nextTime = max(pending.timestamp + 0.02, range.end)
            Self.writeFrame(pending.image, to: destination, delay: Self.frameDelay(
                current: pending.timestamp,
                next: nextTime
            ))
            state.encodedCount += 1
        }
        guard state.encodedCount > 0 else { throw GIFExportError.noFramesEncoded }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(destination) else { throw GIFExportError.finalizeFailed }
        try Task.checkCancellation()
        try GIFExportFileLifecycle.commit(
            from: stagingURL,
            to: destinationURL,
            operations: commitOperations
        )
        progress(1)
        return GIFExportResult(url: destinationURL, frameCount: state.encodedCount)
    }

    private func prepareStagingURL() throws -> URL {
        try GIFExportFileLifecycle.makeStagingDirectory(stagingDirectoryURL)
        let minimumFreeBytes: Int64 = 100_000_000
        for directory in [stagingDirectoryURL, destinationURL.deletingLastPathComponent()] {
            let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let capacity = values?.volumeAvailableCapacityForImportantUsage, capacity < minimumFreeBytes {
                throw GIFExportError.insufficientDiskSpace
            }
        }
        try Task.checkCancellation()
        return GIFExportFileLifecycle.makeStagingURL(in: stagingDirectoryURL)
    }

    private func makeReader() throws -> (AVAssetReader, AVAssetReaderOutput) {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: range.start, preferredTimescale: 600),
            duration: CMTime(seconds: range.duration, preferredTimescale: 600)
        )
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: tracks,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = videoComposition
        guard reader.canAdd(output) else { throw GIFExportError.readerStartFailed }
        reader.add(output)
        return (reader, output)
    }

    private func makeDestination(at url: URL) throws -> CGImageDestination {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            0,
            nil
        ) else { throw GIFExportError.destinationCreationFailed }
        let loopProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(destination, loopProperties as CFDictionary)
        return destination
    }

    private func processNextSample(
        from output: AVAssetReaderOutput,
        destination: CGImageDestination,
        state: inout StreamState
    ) throws -> Bool {
        try Task.checkCancellation()
        guard let sampleBuffer = output.copyNextSampleBuffer() else { return false }
        let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard timestamp >= range.start - 0.000_001, timestamp < range.end else { return true }

        let value = min(1, max(0, (timestamp - range.start) / range.duration))
        let percent = Int(value * 100)
        if percent > state.lastReportedPercent {
            state.lastReportedPercent = percent
            progress(value)
        }
        guard state.cursor.shouldSelect(timestamp: timestamp) else { return true }
        let image = try autoreleasepool { try renderImage(from: sampleBuffer) }
        if let pending = state.pending {
            Self.writeFrame(pending.image, to: destination, delay: Self.frameDelay(
                current: pending.timestamp,
                next: timestamp
            ))
            state.encodedCount += 1
        }
        state.pending = (image, timestamp)
        return true
    }

    private func renderImage(from sampleBuffer: CMSampleBuffer) throws -> CGImage {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            throw GIFExportError.frameRenderFailed
        }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        let size = try options.targetPixelSize(
            sourceWidth: Int(extent.width.rounded()),
            sourceHeight: Int(extent.height.rounded())
        )
        let scaleX = size.width / extent.width
        let scaleY = size.height / extent.height
        let translated = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let scaled = translated.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        guard let rendered = context.createCGImage(
            scaled,
            from: CGRect(x: 0, y: 0, width: size.width, height: size.height),
            format: .RGBA8,
            colorSpace: colorSpace
        ) else { throw GIFExportError.frameRenderFailed }
        return rendered
    }

    private func verifyReaderCompletion(_ reader: AVAssetReader) throws {
        switch reader.status {
        case .completed:
            return
        case .cancelled:
            throw CancellationError()
        default:
            throw reader.error ?? GIFExportError.readerStartFailed
        }
    }

    private static func frameDelay(current: TimeInterval, next: TimeInterval) -> TimeInterval {
        GIFSamplingCursor.frameDelay(currentTimestamp: current, nextTimestamp: next)
    }

    private static func writeFrame(_ image: CGImage, to destination: CGImageDestination, delay: TimeInterval) {
        let gifProperties: [CFString: Any] = [
            kCGImagePropertyGIFDelayTime: delay,
            kCGImagePropertyGIFUnclampedDelayTime: delay
        ]
        let frameProperties: [CFString: Any] = [kCGImagePropertyGIFDictionary: gifProperties]
        CGImageDestinationAddImage(destination, image, frameProperties as CFDictionary)
    }
}
