import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
@testable import PinSnap
import ScreenCaptureKit
import Testing

/// Bounded cooperative yield helper (no fixed sleeps) for MainActor Task hops.
@MainActor
func drainMainActor(until condition: () -> Bool) async -> Bool {
    for _ in 0 ..< 300 {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

struct RecordingCoreLogicTests {
    @Test("Even geometry rounding, top-left sourceRect, scales 1x/1.5x/2x, and negative display origin")
    func geometryEvenAndSourceRect() throws {
        let cases: [(screenPoints: CGSize, pixels: CGSize)] = [
            (CGSize(width: 1440, height: 900), CGSize(width: 1440, height: 900)),
            (CGSize(width: 1440, height: 900), CGSize(width: 2160, height: 1350)),
            (CGSize(width: 1440, height: 900), CGSize(width: 2880, height: 1800))
        ]
        for item in cases {
            let local = CGRect(x: 13.3, y: 42.7, width: 101.3, height: 55.7)
            let config = RecordingConfiguration()
            let geometry = try #require(config.makeGeometry(
                localSelectionRect: local,
                screenSize: item.screenPoints,
                pixelSize: item.pixels
            ))
            #expect(geometry.width >= 2 && geometry.height >= 2)
            #expect(geometry.width % 2 == 0 && geometry.height % 2 == 0)
            #expect(geometry.width == Int(geometry.pixelCropRect.width))
            #expect(geometry.height == Int(geometry.pixelCropRect.height))
            let scaleX = item.pixels.width / item.screenPoints.width
            let scaleY = item.pixels.height / item.screenPoints.height
            #expect(abs(geometry.sourceRect.minX * scaleX - geometry.pixelCropRect.minX) < 0.001)
            #expect(abs(geometry.sourceRect.minY * scaleY - geometry.pixelCropRect.minY) < 0.001)
            #expect(abs(geometry.sourceRect.width * scaleX - CGFloat(geometry.width)) < 0.001)
            #expect(abs(geometry.sourceRect.height * scaleY - CGFloat(geometry.height)) < 0.001)
            let expectedTopOffset = (item.screenPoints.height - local.maxY) * scaleY
            #expect(abs(geometry.pixelCropRect.minY - expectedTopOffset) < scaleY)

            // Negative-origin global AppKit frame -> local AppKit rect -> geometry is translation invariant.
            let negativeScreen = CGRect(
                x: -2560,
                y: -200,
                width: item.screenPoints.width,
                height: item.screenPoints.height
            )
            let global = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: negativeScreen)
            let roundTripLocal = CoordinateConverter.localAppKitRect(fromGlobal: global, screenFrame: negativeScreen)
            #expect(abs(roundTripLocal.minX - local.minX) < 0.0001)
            #expect(abs(roundTripLocal.minY - local.minY) < 0.0001)
            let negativeGeometry = config.makeGeometry(
                localSelectionRect: roundTripLocal,
                screenSize: item.screenPoints,
                pixelSize: item.pixels
            )
            #expect(negativeGeometry == geometry)
        }
    }

    @Test("Resolution caps preserve aspect ratio with even dimensions and degenerate <2px selections are rejected")
    func resolutionCapsAndDegenerate() throws {
        let screen = CGSize(width: 2000, height: 1200)
        let pixels = CGSize(width: 4000, height: 2400)
        let local = CGRect(x: 0, y: 0, width: 2000, height: 1000)
        let capped2560 = try #require(RecordingConfiguration(resolutionCap: .longEdge2560).makeGeometry(
            localSelectionRect: local, screenSize: screen, pixelSize: pixels
        ))
        #expect(max(capped2560.width, capped2560.height) <= 2560)
        #expect(capped2560.width % 2 == 0 && capped2560.height % 2 == 0)
        #expect(abs(Double(capped2560.width) / Double(capped2560.height) - 2.0) < 0.02)

        let capped1920 = try #require(RecordingConfiguration(resolutionCap: .longEdge1920).makeGeometry(
            localSelectionRect: local, screenSize: screen, pixelSize: pixels
        ))
        #expect(max(capped1920.width, capped1920.height) <= 1920)
        #expect(capped1920.width % 2 == 0 && capped1920.height % 2 == 0)

        // 0.4 pt wide at 2x covers a single pixel -> rejected; 0.5 pt exactly -> also rejected below 2 even pixels.
        for tinyWidth in [0.4, 0.5] {
            let tiny = CGRect(x: 10, y: 10, width: tinyWidth, height: 20)
            #expect(RecordingConfiguration().makeGeometry(
                localSelectionRect: tiny, screenSize: screen, pixelSize: pixels
            ) == nil)
        }
        // At 1x a 1.0 pt wide selection is exactly 1 pixel and is also rejected before writer creation.
        #expect(RecordingConfiguration().makeGeometry(
            localSelectionRect: CGRect(x: 0, y: 0, width: 1, height: 50),
            screenSize: CGSize(width: 1000, height: 800),
            pixelSize: CGSize(width: 1000, height: 800)
        ) == nil)
    }

    @Test("SCStream configuration is silent BGRA with cursor option, even dimensions, and bounded queue")
    func streamConfigurationContract() {
        let config = RecordingConfiguration(fps: 60, resolutionCap: .native, showsCursor: true)
        #expect(config.fps == 60)
        #expect(RecordingConfiguration(fps: 24).fps == 30)
        #expect(RecordingConfiguration().fps == 30)
        #expect(RecordingConfiguration().showsCursor)
        let geometry = config.makeGeometry(
            localSelectionRect: CGRect(x: 0, y: 0, width: 101, height: 51),
            screenSize: CGSize(width: 1440, height: 900),
            pixelSize: CGSize(width: 2880, height: 1800)
        )
        let geo = geometry ?? RecordingGeometry(pixelCropRect: .zero, sourceRect: .zero, width: 2, height: 2)
        let scConfig = config.makeStreamConfiguration(geometry: geo)
        #expect(scConfig.capturesAudio == false)
        #expect(scConfig.showsCursor == true)
        #expect(scConfig.pixelFormat == kCVPixelFormatType_32BGRA)
        #expect(scConfig.width % 2 == 0 && scConfig.height % 2 == 0)
        #expect(scConfig.minimumFrameInterval == CMTime(value: 1, timescale: 60))
        #expect(scConfig.queueDepth == 6)
        #expect(scConfig.scalesToFit)
        #expect(RecordingConfiguration(showsCursor: false).makeStreamConfiguration(geometry: geo).showsCursor == false)

        let budget = RecordingBudget.default
        #expect(budget.maxDuration == 600)
        #expect(budget.maxFileBytes == 2 * 1024 * 1024 * 1024)
        #expect(budget.warningFraction == 0.8)
        #expect(budget.minFreeDiskBytes == 500 * 1024 * 1024)
    }

    @MainActor
    @Test("RecordingPreferencesStore persists fps, resolution cap, and default-on cursor")
    func preferencesStorePersistence() throws {
        let suite = "PinSnapTests.RecordingPrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RecordingPreferencesStore(defaults: defaults)
        #expect(store.showsCursor)
        #expect(store.fps == 30)
        #expect(store.resolutionCap == .native)
        store.showsCursor = false
        store.fps = 60
        store.resolutionCap = .longEdge1920
        let reloaded = RecordingPreferencesStore(defaults: defaults)
        #expect(!reloaded.showsCursor)
        #expect(reloaded.fps == 60)
        #expect(reloaded.resolutionCap == .longEdge1920)
    }

    @Test("Session machine legal/illegal transitions, idempotent Stop/Cancel, and generation guards")
    func sessionStateMachineTransitions() {
        var machine = RecordingSessionMachine()
        #expect(machine.state == .idle)
        let gen1 = machine.beginPreparation()
        #expect(gen1 != nil)
        let duplicateBegin = machine.beginPreparation()
        #expect(duplicateBegin == nil)
        // Stop during preparing enters stopping so queued writer frames can drain; late start cannot run.
        let token1 = gen1 ?? 0
        let stopPreparing = machine.requestStop(generation: token1)
        #expect(stopPreparing)
        #expect(machine.state == .stopping)
        let lateRecording = machine.markRecording(generation: token1)
        let lateCancel = machine.requestCancel(generation: token1)
        #expect(!lateRecording && !lateCancel)
        machine.resetToIdle()
        #expect(machine.state == .idle)

        let token2 = machine.beginPreparation() ?? 0
        let record2 = machine.markRecording(generation: token2)
        let duplicateRecord = machine.markRecording(generation: token2)
        let cancel2 = machine.requestCancel(generation: token2)
        #expect(record2 && !duplicateRecord && cancel2)
        machine.resetToIdle()

        let token3 = machine.beginPreparation() ?? 0
        let record3 = machine.markRecording(generation: token3)
        let stop3 = machine.requestStop(generation: token3)
        let doubleStop = machine.requestStop(generation: token3)
        let cancelDuringStop = machine.requestCancel(generation: token3)
        let finish3 = machine.markFinished(generation: token3)
        #expect(record3 && stop3)
        #expect(!doubleStop && !cancelDuringStop)
        #expect(finish3 && machine.state == .finished)

        // Stale callbacks from old session ignored after new session begins.
        let token4 = machine.beginPreparation() ?? 0
        let staleFinish = machine.markFinished(generation: token3)
        let staleInterrupt = machine.markInterrupted(.failed, generation: token3)
        let staleStop = machine.requestStop(generation: token3)
        #expect(token4 != token3)
        #expect(!staleFinish && !staleInterrupt && !staleStop)
        #expect(machine.state == .preparing)
        let interrupt4 = machine.markInterrupted(.systemStoppedStream, generation: token4)
        #expect(interrupt4 && machine.state == .interrupted(.systemStoppedStream))
        let beginAfterInterrupt = machine.beginPreparation()
        #expect(beginAfterInterrupt != nil)
    }

    @Test("Timeline ignores non-complete for content, drops invalid/out-of-order PTS, and extends static tail")
    func timelineFilteringAndTail() {
        var timeline = RecordingTimeline()
        let pts = { (seconds: Double) in CMTime(seconds: seconds, preferredTimescale: 600) }
        #expect(timeline.evaluate(pts: pts(0), status: .started) == .ignoreNonContent)
        #expect(timeline.evaluate(pts: pts(0), status: .blank) == .ignoreNonContent)
        #expect(!timeline.hasStartedSession)
        #expect(timeline.appendedFrameCount == 0)

        #expect(timeline.evaluate(pts: .invalid, status: .complete) == .dropInvalidTimestamp)
        #expect(timeline.evaluate(pts: .invalid, status: .idle) == .ignoreNonContent)
        let indefiniteTime = CMTime.indefinite
        let infTime = CMTime.positiveInfinity
        #expect(timeline.evaluate(pts: indefiniteTime, status: .complete) == .dropInvalidTimestamp)
        #expect(timeline.evaluate(pts: infTime, status: .complete) == .dropInvalidTimestamp)
        #expect(!timeline.hasStartedSession)

        #expect(timeline.evaluate(pts: pts(0), status: .complete) == .append)
        #expect(timeline.hasStartedSession)
        #expect(timeline.evaluate(pts: pts(0), status: .complete) == .dropNonMonotonic)
        #expect(timeline.evaluate(pts: pts(-0.5), status: .complete) == .dropNonMonotonic)
        // Backpressure drop does not advance last appended PTS.
        #expect(timeline.evaluate(pts: pts(0.05), status: .complete, inputReady: false) == .dropBackpressure)
        #expect(timeline.lastAppendedPTS == pts(0))
        #expect(timeline.evaluate(pts: pts(0.033), status: .complete) == .append)
        #expect(timeline.evaluate(pts: pts(1.5), status: .idle) == .ignoreNonContent)
        #expect(timeline.evaluate(pts: pts(3.0), status: .idle) == .ignoreNonContent)
        #expect(timeline.evaluate(pts: pts(2.0), status: .idle) == .ignoreNonContent)

        #expect(timeline.appendedFrameCount == 2)
        #expect(timeline.droppedFrameCount == 6)
        let end = timeline.sessionEndTime
        #expect(end != nil)
        #expect(abs((end?.seconds ?? 0) - 3.0) < 0.0001)
        #expect(abs(timeline.durationSeconds - 3.0) < 0.0001)

        var singleFrame = RecordingTimeline()
        #expect(singleFrame.evaluate(pts: pts(10), status: .complete) == .append)
        #expect(singleFrame.sessionEndTime ?? .zero > CMTime(value: 10, timescale: 1))
        #expect(singleFrame.durationSeconds > 0)
    }

    @Test("Stream error and frame-status mappers map -3821, permission revocation, and frame statuses")
    func streamMapperContracts() {
        let stoppedError = NSError(domain: SCStreamErrorDomain, code: -3821)
        #expect(ScreenRecordingStreamErrorMapper.interruptionReason(
            for: stoppedError, isPermissionGranted: true
        ) == .systemStoppedStream)

        let declined = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
        #expect(ScreenRecordingStreamErrorMapper.interruptionReason(
            for: declined, isPermissionGranted: false
        ) == .permissionRevoked)
        #expect(ScreenRecordingStreamErrorMapper.interruptionReason(
            for: declined, isPermissionGranted: true
        ) == .permissionRevoked)

        let generic = NSError(domain: SCStreamErrorDomain, code: -3811)
        #expect(ScreenRecordingStreamErrorMapper.interruptionReason(
            for: generic, isPermissionGranted: false
        ) == .permissionRevoked)
        #expect(ScreenRecordingStreamErrorMapper.interruptionReason(
            for: generic, isPermissionGranted: true
        ) == .failed)

        let completeRaw = SCFrameStatus.complete.rawValue
        let idleRaw = SCFrameStatus.idle.rawValue
        let startedRaw = SCFrameStatus.started.rawValue
        #expect(ScreenRecordingStreamErrorMapper
            .mapFrameStatus(rawStatus: completeRaw, hasImageBuffer: true) == .complete)
        #expect(ScreenRecordingStreamErrorMapper
            .mapFrameStatus(rawStatus: completeRaw, hasImageBuffer: false) == .other)
        #expect(ScreenRecordingStreamErrorMapper.mapFrameStatus(rawStatus: idleRaw, hasImageBuffer: true) == .idle)
        #expect(ScreenRecordingStreamErrorMapper
            .mapFrameStatus(rawStatus: startedRaw, hasImageBuffer: true) == .started)
        #expect(ScreenRecordingStreamErrorMapper.mapFrameStatus(rawStatus: nil, hasImageBuffer: false) == nil)
    }
}
