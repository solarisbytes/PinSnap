import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
@testable import PinSnap
import ScreenCaptureKit
import Testing

@MainActor
struct RoundOneRecordingWriterSourceTests {
    @Test("R1-11 failed first backend append leaves appendedFrameCount zero and latches out later appends")
    func firstAppendFailureLatchesFailureAndCount() async throws {
        let backend = FailingAppendBackend()
        let failures = R1RecBox(0)
        let writer = VideoAssetWriter(
            testingBackend: backend,
            callbacks: VideoWriterCallbacks(
                onFirstFrameAppended: {},
                onDropWarning: { _ in },
                onFailure: { _ in failures.update { $0 += 1 } }
            )
        )
        for index in 0 ..< 3 {
            try writer.append(
                sampleBuffer: TestSampleBufferFactory.make(pts: CMTime(
                    seconds: Double(index),
                    preferredTimescale: 600
                )),
                status: .complete
            )
        }
        let summary = await writer.currentSummary()
        #expect(summary.appendedFrameCount == 0)
        #expect(backend.appendCalls == 1)
        #expect(failures.get() == 1)
        writer.cancel()
    }

    @Test("R1-11 real AVAssetWriterBackend writes readable MP4 with positive duration and expected dimensions")
    func realAVAssetWriterProducesPlayableMP4() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("R1RealAVWriter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("synthetic.mp4")
        let configuration = RecordingConfiguration(fps: 30)
        let geometry = RecordingGeometry(
            pixelCropRect: CGRect(x: 0, y: 0, width: 64, height: 48),
            sourceRect: CGRect(x: 0, y: 0, width: 64, height: 48),
            width: 64,
            height: 48
        )
        let writer = try VideoAssetWriter(
            outputURL: outputURL,
            geometry: geometry,
            configuration: configuration,
            callbacks: VideoWriterCallbacks(onFirstFrameAppended: {}, onDropWarning: { _ in }, onFailure: { _ in })
        )
        for index in 0 ..< 5 {
            let sample = try makeVideoSampleBuffer(
                pts: CMTime(value: Int64(index), timescale: 30),
                width: 64,
                height: 48,
                grayByte: UInt8(40 + index * 30)
            )
            writer.append(sampleBuffer: sample, status: .complete)
        }
        let result = await withCheckedContinuation { continuation in
            writer.finish { result in continuation.resume(returning: result) }
        }
        let summary = try result.get()
        #expect(summary.appendedFrameCount == 5)
        let fileSize = try #require(
            try (FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value
        )
        #expect(fileSize > 0)

        let asset = AVURLAsset(url: outputURL)
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(videoTracks.first)
        let naturalSize = try await track.load(.naturalSize)
        #expect(abs(naturalSize.width) == 64 && abs(naturalSize.height) == 48)
    }

    private func makeVideoSampleBuffer(
        pts: CMTime,
        width: Int,
        height: Int,
        grayByte: UInt8
    ) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer else {
            throw RecordingTestError.failed
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, Int32(grayByte), CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDescription
        ) == noErr, let formatDescription else {
            throw RecordingTestError.failed
        }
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
        ) == noErr, let sampleBuffer else {
            throw RecordingTestError.failed
        }
        return sampleBuffer
    }

    @Test("R1-12 .stopped frame status delivers systemStopped once and suppresses later -3821 callback")
    func stoppedFrameStatusLatchesTerminalCallback() throws {
        let source = makeBareSource()
        let stoppedReasons = R1RecBox<[RecordingInterruptionReason]>([])
        let sampleCount = R1RecBox(0)
        source.setHandlersForCallbackTesting(RecordingStreamHandlers(
            onSampleBuffer: { _, _ in sampleCount.update { $0 += 1 } },
            onStopped: { reason in stoppedReasons.update { $0.append(reason) } }
        ))

        let sample = try TestSampleBufferFactory.make()
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
            as? [NSMutableDictionary]
        let dictionary = try #require(attachments?.first)
        dictionary[SCStreamFrameInfo.status.rawValue as NSString] = NSNumber(value: SCFrameStatus.stopped.rawValue)

        source.handleSampleBuffer(sample)
        source.handleSampleBuffer(sample)
        source.handleStreamStopError(NSError(domain: SCStreamErrorDomain, code: -3821))

        #expect(stoppedReasons.get() == [.systemStoppedStream])
        #expect(sampleCount.get() == 0)
        source.stop()
    }

    @Test("R1-12 filter refresh retries until window count matches and stop cancels pending retry")
    func filterRefreshRetriesAndCancellation() async {
        let source = makeBareSource()
        let attempts = R1RecBox(0)
        let delays = R1RecBox<[TimeInterval]>([])
        source.filterRetrySleeper = { delay in delays.update { $0.append(delay) } }
        source.filterUpdateOperationOverride = {
            attempts.update { count -> Bool in
                count += 1
                return count >= 3
            }
        }
        source.scheduleFilterRefresh()
        await source.currentFilterUpdateTask()?.value
        #expect(attempts.get() == 3)
        #expect(delays.get().count == 3)
        #expect((delays.get().last ?? 0) > (delays.get().first ?? 0))

        // Pending sleeper is cancelled by stop() before any attempt runs, without fixed sleeps.
        let sleeperEntered = R1RecBox<CheckedContinuation<Void, Never>?>(nil)
        source.filterRetrySleeper = { _ in
            try await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    sleeperEntered.update { $0 = continuation }
                }
                try Task.checkCancellation()
            } onCancel: {
                sleeperEntered.get()?.resume()
            }
        }
        let attemptCounter = R1RecBox(0)
        source.filterUpdateOperationOverride = {
            attemptCounter.update { $0 += 1 }
            return false
        }
        source.scheduleFilterRefresh()
        let refreshTask = source.currentFilterUpdateTask()
        #expect(await drainMainActor { sleeperEntered.get() != nil } || sleeperEntered.get() != nil)
        source.stop()
        await refreshTask?.value
        #expect(attemptCounter.get() == 0)
    }

    private func makeBareSource() -> ScreenRecordingSource {
        let spec = RecordingStreamSpec(
            displayID: 99,
            geometry: RecordingGeometry(
                pixelCropRect: CGRect(x: 0, y: 0, width: 100, height: 80),
                sourceRect: CGRect(x: 0, y: 0, width: 100, height: 80),
                width: 100,
                height: 80
            ),
            configuration: RecordingConfiguration(),
            excludedWindowNumbers: [70001, 70002]
        )
        return ScreenRecordingSource(spec: spec, permissionGrantedProvider: { true })
    }
}
