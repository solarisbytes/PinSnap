import AppKit

extension CaptureManager {
    func resolveAllScreenSnapshots() -> [CaptureScreenSnapshot] {
        NSScreen.screens.compactMap { screen in
            guard let displayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            return CaptureScreenSnapshot(
                frame: screen.frame,
                scale: screen.backingScaleFactor,
                displayID: displayNumber.uint32Value
            )
        }
    }

    func performMultiScreenCapture(
        primarySnapshot: CaptureScreenSnapshot,
        snapshots: [CaptureScreenSnapshot],
        windowCandidates: [CGRect]
    ) {
        previousFrontmostApp = NSWorkspace.shared.frontmostApplication
        isCapturingTransition = true
        captureRequestID &+= 1
        let requestID = captureRequestID
        let captureHDR = isHDRCaptureEligible
        captureTask = Task { [weak self, screenCaptureService] in
            guard let self else { return }
            defer {
                if self.captureRequestID == requestID {
                    self.isCapturingTransition = false
                    self.captureTask = nil
                }
            }
            do {
                let excludedNumbers = (extraExcludedWindowNumbersProvider?() ?? []).filter { $0 > 0 }
                let result = try await captureTiles(
                    snapshots: snapshots,
                    service: screenCaptureService,
                    excludingWindowNumbers: excludedNumbers,
                    captureHDR: captureHDR
                )
                try Task.checkCancellation()
                guard !Task.isCancelled, captureRequestID == requestID, activeSession == nil,
                      let layout = MultiScreenLayout(tiles: result.tiles, primaryDisplayID: primarySnapshot.displayID)
                else { return }
                presentMultiScreenSession(
                    layout: layout,
                    windowCandidates: windowCandidates,
                    capturedHDRFrames: result.hdrFrames,
                    hdrCaptureMode: captureHDR ? .hdrRequested : .sdrOnly
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, captureRequestID == requestID else { return }
                previousFrontmostApp = nil
                logger.error("Multi-screen capture failed: \(error.localizedDescription, privacy: .public)")
                onCaptureError?(L10n.tr("capture.failed.permission"))
            }
        }
    }

    func presentMultiScreenSession(
        layout: MultiScreenLayout,
        windowCandidates: [CGRect],
        capturedHDRFrames: [CGDirectDisplayID: CapturedFrame] = [:],
        hdrCaptureMode: HDRCaptureMode = .sdrOnly
    ) {
        let session = CaptureSession(
            multiScreenLayout: layout,
            magnifierEnabled: isMagnifierEnabled,
            windowCandidates: windowCandidates,
            preferencesStore: preferencesStore,
            historyStore: historyStore,
            capturedHDRFrames: capturedHDRFrames,
            hdrCaptureMode: hdrCaptureMode
        )
        configureAndStartSession(session)
    }

    func presentSession(
        screenFrame: CGRect,
        image: CGImage,
        windowCandidates: [CGRect],
        capturedHDRFrames: [CGDirectDisplayID: CapturedFrame] = [:],
        hdrCaptureMode: HDRCaptureMode = .sdrOnly
    ) {
        let session = CaptureSession(
            screenFrame: screenFrame,
            image: image,
            magnifierEnabled: isMagnifierEnabled,
            windowCandidates: windowCandidates,
            preferencesStore: preferencesStore,
            historyStore: historyStore,
            capturedHDRFrames: capturedHDRFrames,
            hdrCaptureMode: hdrCaptureMode
        )
        configureAndStartSession(session)
    }

    private func captureTiles(
        snapshots: [CaptureScreenSnapshot],
        service: ScreenCapturing,
        excludingWindowNumbers: [Int],
        captureHDR: Bool
    ) async throws -> (tiles: [DisplayCaptureTile], hdrFrames: [CGDirectDisplayID: CapturedFrame]) {
        try await withThrowingTaskGroup(
            of: (DisplayCaptureTile, (displayID: CGDirectDisplayID, frame: CapturedFrame)?).self
        ) { group in
            for snapshot in snapshots {
                let pixelSize = CGSize(
                    width: snapshot.frame.width * snapshot.scale,
                    height: snapshot.frame.height * snapshot.scale
                )
                group.addTask {
                    let frame: CapturedFrame
                    if captureHDR {
                        frame = try await service.captureFullFrame(
                            displayID: snapshot.displayID,
                            pixelSize: pixelSize,
                            excludingWindowNumbers: excludingWindowNumbers,
                            hdrPreset: .localDisplay
                        )
                    } else {
                        let sdr = try await service.captureFullScreen(
                            displayID: snapshot.displayID,
                            pixelSize: pixelSize,
                            excludingWindowNumbers: excludingWindowNumbers
                        )
                        frame = .sdrOnly(sdr)
                    }
                    try Task.checkCancellation()
                    return (
                        DisplayCaptureTile(
                            displayID: snapshot.displayID,
                            frame: snapshot.frame,
                            scale: snapshot.scale,
                            image: frame.sdrImage
                        ),
                        captureHDR ? (snapshot.displayID, frame) : nil
                    )
                }
            }
            var tiles: [DisplayCaptureTile] = []
            var hdrFrames: [CGDirectDisplayID: CapturedFrame] = [:]
            for try await (tile, hdrEntry) in group {
                tiles.append(tile)
                if let hdrEntry { hdrFrames[hdrEntry.displayID] = hdrEntry.frame }
            }
            return (tiles, hdrFrames)
        }
    }
}
