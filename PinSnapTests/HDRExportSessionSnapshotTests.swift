import AppKit
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct HDRExportSessionSnapshotTests {
    private func makeSDRHDRPair(
        width: Int,
        height: Int
    ) throws -> CapturedFrame {
        let hdr = try HDRTestFixtures.makeExtendedHDRImage(width: width, height: height, headroom: 2.5)
        let sdr = try HDRTestFixtures.makeSDRImage(width: width, height: height, gray: 0.4)
        return CapturedFrame(hdrImage: hdr, sdrImage: sdr, sourceHeadroom: 2.5, sourceColorSpaceSummary: "fixture")
    }

    private func makeSingleScreenSession() throws -> CaptureSession {
        let frame = try makeSDRHDRPair(width: 200, height: 160)
        let session = CaptureSession(
            screenFrame: CGRect(x: -1500, y: 0, width: 200, height: 160),
            image: frame.sdrImage,
            capturedHDRFrames: [42: frame],
            hdrCaptureMode: .hdrRequested
        )
        session.selectionView.selectionRect = CGRect(x: 20, y: 30, width: 50, height: 40)
        return session
    }

    @Test("Single-screen HDR snapshot defers 16F crop and keeps sdrCroppedImage on SDR pixels")
    func singleScreenSnapshotAndCrop() throws {
        guard #available(macOS 15.0, *) else { return }
        let session = try makeSingleScreenSession()
        let sdrCrop = try #require(session.sdrCroppedImage())
        #expect(sdrCrop.bitsPerComponent == 8)
        #expect(sdrCrop.width == 50 && sdrCrop.height == 40)
        #expect(session.croppedImage()?.width == sdrCrop.width)
        let snapshot = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        #expect(snapshot.hdrPassthroughEligible)
        #expect(snapshot.initialSaveFormat(defaultFormat: .png) == .heic)
        #expect(snapshot.representation(destination: .ocr, targetFormat: nil)
            == .sdrRendered(format: .png, reason: .sdrOnlyDestination))
        #expect(snapshot.representation(destination: .pin, targetFormat: nil)
            == .sdrRendered(format: .png, reason: .pinCanonicalSDR))
        let renderedHDR = try snapshot.render(destination: .savePanel, targetFormat: .heic)
        #expect(renderedHDR.isHDRPassthrough)
        #expect(renderedHDR.format == .heic)
        #expect(renderedHDR.image.bitsPerComponent == 16)
        #expect(renderedHDR.image.contentHeadroom == 2.5)
        #expect(renderedHDR.image.width == 50 && renderedHDR.image.height == 40)
        let renderedSDR = try snapshot.render(destination: .savePanel, targetFormat: .png)
        #expect(!renderedSDR.isHDRPassthrough && renderedSDR.image.bitsPerComponent == 8)
        session.finish(reason: .cancel)
    }

    @Test("Removing annotations/restoring style/zoom re-enables HDR in same session")
    func singleScreenSessionRestoresHDRAfterEdits() throws {
        let session = try makeSingleScreenSession()
        let baseWidth = session.sdrCroppedImage()?.width
        session.selectionView.history.append(AnnotationItem(kind: .rectangle(rect: CGRect(
            x: 30,
            y: 40,
            width: 10,
            height: 10
        ))))
        let annotatedSnapshot = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        #expect(annotatedSnapshot.representation(destination: .savePanel, targetFormat: .heic)
            == .sdrRendered(format: .heic, reason: .annotationsPresent))
        #expect(!annotatedSnapshot.hdrPassthroughEligible)
        #expect(session.capturedHDRFrames.values.contains { $0.hdrImage != nil })

        session.selectionView.history.clear()
        #expect(session.makeExportSourceSnapshot(preferHDRHEIC: true)?.hdrPassthroughEligible == true)
        session.selectionView.activeExportStyle = .cardPreset
        #expect(session.makeExportSourceSnapshot(preferHDRHEIC: true)?.representation(
            destination: .savePanel,
            targetFormat: .heic
        )
            == .sdrRendered(format: .heic, reason: .nonDefaultExportStyle))
        session.selectionView.activeExportStyle = .none
        session.selectionView.contentSourceRect = CGRect(x: 25, y: 40, width: 25, height: 20)
        let zoomed = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        #expect(zoomed.representation(destination: .quickSave, targetFormat: .heic)
            == .sdrRendered(format: .heic, reason: .contentZoomed))
        #expect(zoomed.sdrImage.width == baseWidth)
        session.finish(reason: .cancel)
    }

    @Test("Two-tile multi-screen session routes single-tile HDR via tile-local geometry and crosses via SDR stitch")
    func multiScreenTileRouting() throws {
        guard #available(macOS 15.0, *) else { return }
        // Tile A: negative-origin 800x600 pt at 2x; Tile B: origin 0,0 800x600 pt at 1x.
        let tileAFrame = CGRect(x: -1000, y: 0, width: 800, height: 600)
        let tileBFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let frameA = try makeSDRHDRPair(width: 1600, height: 1200)
        let frameB = try makeSDRHDRPair(width: 800, height: 600)
        let tiles = [
            DisplayCaptureTile(displayID: 10, frame: tileAFrame, scale: 2, image: frameA.sdrImage),
            DisplayCaptureTile(displayID: 20, frame: tileBFrame, scale: 1, image: frameB.sdrImage)
        ]
        let layout = try #require(MultiScreenLayout(tiles: tiles, primaryDisplayID: 20))
        let session = CaptureSession(
            multiScreenLayout: layout,
            capturedHDRFrames: [10: frameA, 20: frameB],
            hdrCaptureMode: .hdrRequested
        )
        // Overlay preview uses SDR primary tile image.
        #expect(session.image.width == 800 && session.image.height == 600)
        #expect(session.image.bitsPerComponent == 8)

        // Selection wholly in negative-origin 2x tile A: global (-900,100,200,100).
        let globalInA = CGRect(x: -900, y: 100, width: 200, height: 100)
        session.selectionView.selectionRect = layout.primaryLocalRect(fromGlobal: globalInA)
        let snapA = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        #expect(!snapA.selectionCrossesStitchedTiles)
        #expect(snapA.hdrPassthroughEligible)
        #expect(snapA.hdrPixelRect == CGRect(x: 200, y: 800, width: 400, height: 200))
        #expect(try snapA.render(destination: .quickSave, targetFormat: .heic).image.width == 400)

        // Selection wholly in 1x tile B uses tile B's scale -> 100x50 px crop (not tile A 2x scale).
        let globalInB = CGRect(x: 100, y: 100, width: 100, height: 50)
        session.selectionView.selectionRect = layout.primaryLocalRect(fromGlobal: globalInB)
        let snapB = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        #expect(snapB.hdrPixelRect == CGRect(x: 100, y: 450, width: 100, height: 50))
        let cropB = try snapB.render(destination: .savePanel, targetFormat: .heic).image
        #expect(cropB.width == 100 && cropB.height == 50)

        // Cross-tile selection never invokes HDR passthrough and matches MultiScreenStitcher SDR size.
        let crossGlobal = CGRect(x: -50, y: 100, width: 100, height: 50)
        session.selectionView.selectionRect = layout.primaryLocalRect(fromGlobal: crossGlobal)
        let crossSnap = try #require(session.makeExportSourceSnapshot(preferHDRHEIC: true))
        #expect(crossSnap.selectionCrossesStitchedTiles)
        #expect(crossSnap.representation(destination: .savePanel, targetFormat: .heic)
            == .sdrRendered(format: .heic, reason: .crossTileSelection))
        #expect(!crossSnap.hdrPassthroughEligible)
        #expect(crossSnap.sdrImage.width == session.sdrCroppedImage()?.width)
        #expect(crossSnap.sdrImage.bitsPerComponent == 8)
    }

    @Test("Downgrade hint is deduplicated per reason transition and resets when HDR returns")
    func downgradeHintDeduplication() throws {
        let board = NSPasteboard(name: .init("PinSnapTests.HDRHint.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let manager = try CaptureManager(
            permissionService: HDRTestPermission(),
            screenCaptureService: HDRScriptedCapture(sdrImage: HDRTestFixtures.makeSDRImage()),
            pasteboardService: PasteboardService(pasteboard: board),
            pinManager: PinManager(),
            preferencesStore: CapturePreferencesStore(defaults: makeIsolatedDefaults())
        )
        let frame = try makeSDRHDRPair(width: 200, height: 160)
        let session = CaptureSession(
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 160),
            image: frame.sdrImage,
            capturedHDRFrames: [1: frame],
            hdrCaptureMode: .hdrRequested
        )
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 40)
        var messages: [String] = []
        manager.onStatusMessage = { messages.append($0) }
        let notify: (CaptureSession) -> Void = { current in
            guard let snap = current.makeExportSourceSnapshot(preferHDRHEIC: true) else { return }
            presentHint(manager: manager, session: current, snapshot: snap)
        }
        let expectedHint = L10n.tr("capture.hdr.downgrade.exportStyle")
        session.selectionView.activeExportStyle = .cardPreset
        notify(session)
        #expect(session.lastHDRDowngradeHintReason == .nonDefaultExportStyle)
        #expect(messages == [expectedHint])
        #expect(session.selectionView.hintText == nil)
        notify(session)
        #expect(messages == [expectedHint])

        session.selectionView.activeExportStyle = .none
        notify(session)
        #expect(session.lastHDRDowngradeHintReason == nil)
        session.selectionView.activeExportStyle = .cardPreset
        notify(session)
        #expect(messages == [expectedHint, expectedHint])
        session.finish(reason: .cancel)
    }

    private func presentHint(
        manager: CaptureManager,
        session: CaptureSession,
        snapshot: CaptureExportSourceSnapshot
    ) {
        manager.presentHDRDowngradeHintIfNeeded(
            session: session,
            snapshot: snapshot,
            destination: .savePanel,
            targetFormat: .heic
        )
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let name = "PinSnapTests.HDRDefaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
