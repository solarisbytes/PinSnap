import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PinSnap
import Testing
import UniformTypeIdentifiers

@MainActor
struct HDRClipboardRaceTests {
    @Test("Inline Copy HEIC is cropped to non-zero-offset selection and not full screen")
    func inlineHEICIsCroppedAndCarriesGainMap() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeHDRManagerFixture()
        defer { cleanupHDRManagerFixture(fixture) }
        let session = try #require(fixture.manager.activeSession)

        // Right half of fixture is dark red (~0.2), left half is HDR bright (~4.0).
        session.selectionView.selectionRect = CGRect(x: 70, y: 15, width: 40, height: 30)
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        await fixture.manager.inlineCopyTask?.value

        let heicData = try #require(fixture.board.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)))
        let heicImage = try decodeHEICImage(heicData)
        #expect(heicImage.width == 40 && heicImage.height == 30)
        let rightMean = try meanRedChannel(heicImage)
        #expect(rightMean < 100)
        #expect(HDRTestFixtures.hasISOAuxiliaryData(in: heicData))
        let pngData = try #require(fixture.board.data(forType: .png))
        let pngImage = try #require(decodePNG(pngData))
        #expect(pngImage.width == 40 && pngImage.height == 30)

        let snapshot = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        let renderedHDR = try snapshot.render(destination: .inlineCopy, targetFormat: .heic)
        #expect(abs(renderedHDR.image.contentHeadroom - 2.5) < 0.01)

        // Now copy the bright left subrect: decoded HEIC pixels prove subrect, not stale/full-screen pixels.
        session.selectionView.selectionRect = CGRect(x: 5, y: 15, width: 40, height: 30)
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        await fixture.manager.inlineCopyTask?.value
        let leftData = try #require(fixture.board.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)))
        let leftImage = try decodeHEICImage(leftData)
        #expect(leftImage.width == 40 && leftImage.height == 30)
        let leftMean = try meanRedChannel(leftImage)
        #expect(leftMean > rightMean + 40, "leftMean=\(leftMean) rightMean=\(rightMean)")
        #expect(HDRTestFixtures.hasISOAuxiliaryData(in: leftData))
    }

    @Test("External clipboard change during gated HEIC encode prevents stale commit and alerts")
    func inlineCopyAbortsWhenPasteboardChangesDuringEncode() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeHDRManagerFixture()
        defer { cleanupHDRManagerFixture(fixture) }
        fixture.board.setString("original-clipboard", forType: .string)
        fixture.manager.onCaptureError = { _ in
            Issue.record("Superseded clipboard copy must not report an error")
        }
        let gate = TestSemaphoreGate()
        fixture.manager.hdrInlineHEICEncoder = { image in
            gate.markStarted()
            gate.waitUntilReleased()
            return try ImageExportEncoder.encodeHDRHEIC(image)
        }

        let session = try #require(fixture.manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 5, y: 10, width: 40, height: 30)
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        #expect(await eventuallyAsync { gate.hasStarted() })

        fixture.board.clearContents()
        fixture.board.setString("external-newer-clipboard", forType: .string)
        gate.release()
        await fixture.manager.inlineCopyTask?.value

        #expect(fixture.board.string(forType: .string) == "external-newer-clipboard")
        #expect(fixture.board.pasteboardItems?.count == 1)
        #expect(fixture.board.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)) == nil)
    }

    @Test("Newer PinSnap SDR copy invalidates gated HDR inline copy without stale alert")
    func inlineCopyCancelledByNewerSDRPinSnapCopy() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeHDRManagerFixture()
        defer { cleanupHDRManagerFixture(fixture) }
        fixture.board.setString("prior", forType: .string)
        var errors: [String] = []
        fixture.manager.onCaptureError = { errors.append($0) }
        let gate = TestSemaphoreGate()
        fixture.manager.hdrInlineHEICEncoder = { image in
            gate.markStarted()
            gate.waitUntilReleased()
            return try ImageExportEncoder.encodeHDRHEIC(image)
        }

        let session = try #require(fixture.manager.activeSession)
        session.selectionView.selectionRect = CGRect(x: 5, y: 10, width: 40, height: 30)
        #expect(fixture.manager.exportSelection(from: session, reason: .copy) == nil)
        #expect(await eventuallyAsync { gate.hasStarted() })

        let sdrOther = try HDRTestFixtures.makeSDRImage(width: 20, height: 20, gray: 0.8)
        managerWriteSDR(fixture.manager, image: sdrOther)
        gate.release()
        await fixture.manager.inlineCopyTask?.value

        #expect(fixture.board.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)) == nil)
        #expect(errors.isEmpty)
        #expect(fixture.board.pasteboardItems?.count == 1)
        #expect(fixture.board.data(forType: .tiff) != nil || fixture.board.data(forType: .png) != nil)
    }

    private func managerWriteSDR(_ manager: CaptureManager, image: CGImage) {
        // Route through PasteboardService after cancelling inline task just as a newer SDR export does.
        manager.invalidateInlineCopyForNewExport()
        #expect(manager.pasteboardService.writeImage(image, pointSize: CGSize(width: 20, height: 20)))
    }

    @Test("Snapshot fileCopy render uses pre-render changeCount and does not clobber external copy")
    func fileCopyRenderUsesPreRenderChangeCount() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeHDRManagerFixture()
        defer { cleanupHDRManagerFixture(fixture) }
        fixture.board.setString("before-file-copy", forType: .string)
        var errors: [String] = []
        fixture.manager.onCaptureError = { errors.append($0) }
        let gate = TestSemaphoreGate()
        fixture.manager.fileCopySnapshotRenderer = { snapshot, format in
            gate.markStarted()
            gate.waitUntilReleased()
            return try snapshot.render(destination: .fileCopy, targetFormat: format)
        }
        let snapshot = try #require(fixture.manager.activeSession?.makeExportSourceSnapshot(preferHDRHEIC: true))
        fixture.manager.copyImageAsFileAsync(snapshot: snapshot, successMessage: "copied")
        #expect(await eventuallyAsync { gate.hasStarted() })
        fixture.board.clearContents()
        fixture.board.setString("external-during-render", forType: .string)
        gate.release()
        #expect(await waitUntilMainActor { fixture.manager.fileCopyTasks.isEmpty })
        #expect(fixture.board.string(forType: .string) == "external-during-render")
        #expect(errors.isEmpty)
        #expect(hdrImageFileLeftovers(in: fixture.tempStore.directoryURL).isEmpty)
    }

    @Test("fileCopy snapshot render failure alerts once and cancellation stays silent with zero temp files")
    func fileCopyRenderFailureAndCancellation() async throws {
        guard #available(macOS 15.0, *) else { return }
        let fixture = try makeHDRManagerFixture()
        defer { cleanupHDRManagerFixture(fixture) }
        fixture.board.setString("keep-me", forType: .string)
        var errors: [String] = []
        fixture.manager.onCaptureError = { errors.append($0) }
        let snapshot = try #require(fixture.manager.activeSession?.makeExportSourceSnapshot(preferHDRHEIC: true))

        fixture.manager.fileCopySnapshotRenderer = { _, _ -> RenderedExportImage in
            throw HDRTestError.simulatedFailure
        }
        fixture.manager.copyImageAsFileAsync(snapshot: snapshot, successMessage: "copied")
        #expect(await waitUntilMainActor { fixture.manager.fileCopyTasks.isEmpty })
        #expect(errors == [L10n.tr("capture.hdr.copyFailed")])
        #expect(fixture.board.string(forType: .string) == "keep-me")

        errors = []
        let gate = TestSemaphoreGate()
        fixture.manager.fileCopySnapshotRenderer = { snapshot, format in
            gate.markStarted()
            gate.waitUntilReleased()
            return try snapshot.render(destination: .fileCopy, targetFormat: format)
        }
        fixture.manager.copyImageAsFileAsync(snapshot: snapshot, successMessage: "copied")
        #expect(await eventuallyAsync { gate.hasStarted() })
        fixture.manager.cancelPendingFileCopies()
        gate.release()
        #expect(await waitUntilMainActor { fixture.manager.fileCopyTasks.isEmpty })
        #expect(errors.isEmpty)
        #expect(fixture.board.string(forType: .string) == "keep-me")
        #expect(hdrImageFileLeftovers(in: fixture.tempStore.directoryURL).isEmpty)
    }
}
