import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
@testable import PinSnap
import Testing

private enum GIFExportLifecycleTestError: Error {
    case expectedFailure
}

struct GIFExportConfigurationTests {
    @Test("GIF options reject implicit over-duration and validate explicit time ranges")
    func timeRangeBoundaries() throws {
        var options = GIFExportOptions()
        #expect(throws: GIFExportError.durationExceedsLimit) {
            try options.timeRange(sourceDuration: 20)
        }
        options.duration = 15
        let tail = try options.timeRange(sourceDuration: 15)
        #expect(tail.start == 0 && abs(tail.end - 15) < 0.0001)

        options.startTime = 5
        options.duration = 10
        let middle = try options.timeRange(sourceDuration: 20)
        #expect(middle.start == 5 && abs(middle.end - 15) < 0.0001)

        options.startTime = 10.000_01
        options.duration = 10
        #expect(throws: GIFExportError.invalidTimeRange) {
            try options.timeRange(sourceDuration: 20)
        }
        options.startTime = 20
        options.duration = 1
        #expect(throws: GIFExportError.invalidTimeRange) {
            try options.timeRange(sourceDuration: 20)
        }
        options.startTime = 0
        options.duration = 0
        #expect(throws: GIFExportError.invalidTimeRange) {
            try options.timeRange(sourceDuration: 20)
        }
        options.duration = 15.000_000_5
        #expect(throws: GIFExportError.durationExceedsLimit) {
            try options.timeRange(sourceDuration: 20)
        }
        options.duration = 1
        options.framesPerSecond = 15
        #expect(throws: GIFExportError.unsupportedOptions) {
            try options.timeRange(sourceDuration: 20)
        }
    }

    @Test("Pixel scaling bounds both width and total pixels without upscaling")
    func pixelBounds() throws {
        let options = GIFExportOptions()
        #expect(try options.targetPixelSize(sourceWidth: 320, sourceHeight: 200) == CGSize(width: 320, height: 200))
        let portrait = try options.targetPixelSize(sourceWidth: 1080, sourceHeight: 1920)
        #expect(portrait.width <= 960 && portrait.height <= 1080)
        #expect(portrait.width * portrait.height <= Double(GIFExportOptions.maximumPixelCount))
        let landscape = try options.targetPixelSize(sourceWidth: 3840, sourceHeight: 2160)
        #expect(landscape.width == 960)
        #expect(landscape.width * landscape.height <= Double(GIFExportOptions.maximumPixelCount))
        let extreme = try options.targetPixelSize(sourceWidth: 1, sourceHeight: 600_000)
        #expect(extreme.width >= 1 && extreme.height >= 1)
        #expect(extreme.width * extreme.height <= Double(GIFExportOptions.maximumPixelCount))
        let extremePortrait = try options.targetPixelSize(sourceWidth: 600_000, sourceHeight: 1)
        #expect(extremePortrait.width <= CGFloat(GIFExportOptions.defaultMaximumWidth))
        #expect(extremePortrait.width * extremePortrait.height <= Double(GIFExportOptions.maximumPixelCount))
    }

    @Test("Sampling cursor and frame delay produce monotonic bounded cadence")
    func samplingCursor() {
        var cursor = GIFSamplingCursor(startTime: 0, endTime: 0.4, framesPerSecond: 10)
        let timestamps = [0.0, 0.04, 0.08, 0.12, 0.2, 0.35, 0.4]
        let selected = timestamps.filter { cursor.shouldSelect(timestamp: $0) }
        #expect(selected == [0, 0.12, 0.2, 0.35])
        #expect(GIFSamplingCursor.frameDelay(currentTimestamp: 0, nextTimestamp: 0.1) == 0.1)
        #expect(GIFSamplingCursor.frameDelay(currentTimestamp: 0, nextTimestamp: 0.08) == 0.08)
        #expect(GIFSamplingCursor.frameDelay(currentTimestamp: 0, nextTimestamp: 0.01) == 0.02)
    }

    @Test("Interval input and source render-size bounds fail explicitly")
    func intervalAndSourceSizeValidation() throws {
        let parsed = try GIFExportIntervalInput.parse(
            startText: "2,5",
            durationText: " 10 ",
            sourceDuration: 20
        )
        #expect(parsed.startTime == 2.5 && parsed.duration == 10)
        #expect(throws: GIFExportError.invalidTimeRange) {
            try GIFExportIntervalInput.parse(startText: "abc", durationText: "1", sourceDuration: 20)
        }
        #expect(throws: GIFExportError.durationExceedsLimit) {
            try GIFExportIntervalInput.parse(startText: "0", durationText: "15.1", sourceDuration: 20)
        }
        let options = GIFExportOptions()
        #expect(throws: GIFExportError.sourceTooLarge) {
            try options.validateSourceRenderSize(CGSize(width: 50001, height: 1000))
        }
        #expect(throws: GIFExportError.sourceTooLarge) {
            try options.validateSourceRenderSize(CGSize(width: 0, height: 100))
        }
        try options.validateSourceRenderSize(CGSize(width: 8000, height: 6000))
    }

    @Test("GIF orphan cleanup only removes owned regular partial files")
    func orphanCleanupBoundaries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let owned = root.appendingPathComponent("export-a.partial.gif")
        let otherFormat = root.appendingPathComponent("export-a.partial.mp4")
        let unrelated = root.appendingPathComponent("keep.partial.gif")
        let directory = root.appendingPathComponent("export-dir.partial.gif", isDirectory: true)
        for url in [owned, otherFormat, unrelated] {
            try Data("x".utf8).write(to: url)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let symlink = root.appendingPathComponent("export-link.partial.gif")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: unrelated)

        #expect(GIFExportFileLifecycle.cleanOrphanPartials(in: root) == 1)
        #expect(!FileManager.default.fileExists(atPath: owned.path))
        #expect(FileManager.default.fileExists(atPath: otherFormat.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(FileManager.default.fileExists(atPath: symlink.path))
    }

    @Test("Commit uses only atomic target URL writes and never creates siblings")
    func commitAtomicAndFailurePreserveOldFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
        let destinationDir = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let stagingURL = stagingDir.appendingPathComponent("new.partial.gif")
        let targetURL = destinationDir.appendingPathComponent("result.gif")
        try Data("new-gif".utf8).write(to: stagingURL)
        try Data("old-gif".utf8).write(to: targetURL)

        let writtenToSelectedURL = TestLockBox(false)
        let operations = GIFExportFileLifecycle.CommitOperations(
            atomicDataWrite: { data, url in
                #expect(url == targetURL)
                writtenToSelectedURL.update { $0 = true }
                try data.write(to: url, options: [.atomic])
            }
        )
        try GIFExportFileLifecycle.commit(from: stagingURL, to: targetURL, operations: operations)
        #expect(writtenToSelectedURL.get())
        #expect(try Data(contentsOf: targetURL) == Data("new-gif".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: destinationDir.path) == ["result.gif"])

        try Data("newer-gif".utf8).write(to: stagingURL)
        let failing = GIFExportFileLifecycle.CommitOperations(
            atomicDataWrite: { _, _ in throw GIFExportLifecycleTestError.expectedFailure }
        )
        #expect(throws: GIFExportLifecycleTestError.self) {
            try GIFExportFileLifecycle.commit(from: stagingURL, to: targetURL, operations: failing)
        }
        #expect(try Data(contentsOf: targetURL) == Data("new-gif".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: destinationDir.path) == ["result.gif"])
    }

    @Test("Same-file detection rejects symlink and hardlink destinations while allowing distinct files")
    func sameFileDetection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("source.mp4")
        try Data("source".utf8).write(to: source)
        let symlink = root.appendingPathComponent("link.mp4")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: source)
        let hardlink = root.appendingPathComponent("hard.mp4")
        try FileManager.default.linkItem(at: source, to: hardlink)
        let distinct = root.appendingPathComponent("distinct.gif")
        try Data("gif".utf8).write(to: distinct)

        #expect(GIFExportFileLifecycle.refersToSameFile(source, source))
        #expect(GIFExportFileLifecycle.refersToSameFile(source, symlink))
        #expect(GIFExportFileLifecycle.refersToSameFile(source, hardlink))
        #expect(!GIFExportFileLifecycle.refersToSameFile(source, distinct))
        #expect(throws: GIFExportError.invalidDestination) {
            try GIFExportFileLifecycle.commit(from: source, to: symlink)
        }
        #expect(try Data(contentsOf: source) == Data("source".utf8))
    }
}
