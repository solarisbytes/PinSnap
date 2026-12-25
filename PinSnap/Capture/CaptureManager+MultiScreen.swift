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
                let tiles = try await captureTiles(
                    snapshots: snapshots,
                    service: screenCaptureService,
                    excludingWindowNumbers: excludedNumbers
                )
                guard !Task.isCancelled, captureRequestID == requestID, activeSession == nil,
                      let layout = MultiScreenLayout(tiles: tiles, primaryDisplayID: primarySnapshot.displayID)
                else { return }
                presentMultiScreenSession(layout: layout, windowCandidates: windowCandidates)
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

    func presentMultiScreenSession(layout: MultiScreenLayout, windowCandidates: [CGRect]) {
        let session = CaptureSession(
            multiScreenLayout: layout,
            magnifierEnabled: isMagnifierEnabled,
            windowCandidates: windowCandidates,
            preferencesStore: preferencesStore,
            historyStore: historyStore
        )
        configureAndStartSession(session)
    }

    func presentSession(screenFrame: CGRect, image: CGImage, windowCandidates: [CGRect]) {
        let session = CaptureSession(
            screenFrame: screenFrame,
            image: image,
            magnifierEnabled: isMagnifierEnabled,
            windowCandidates: windowCandidates,
            preferencesStore: preferencesStore,
            historyStore: historyStore
        )
        configureAndStartSession(session)
    }

    private func captureTiles(
        snapshots: [CaptureScreenSnapshot],
        service: ScreenCapturing,
        excludingWindowNumbers: [Int]
    ) async throws -> [DisplayCaptureTile] {
        try await withThrowingTaskGroup(of: DisplayCaptureTile.self) { group in
            for snapshot in snapshots {
                let pixelSize = CGSize(
                    width: snapshot.frame.width * snapshot.scale,
                    height: snapshot.frame.height * snapshot.scale
                )
                group.addTask {
                    let image = try await service.captureFullScreen(
                        displayID: snapshot.displayID,
                        pixelSize: pixelSize,
                        excludingWindowNumbers: excludingWindowNumbers
                    )
                    return DisplayCaptureTile(
                        displayID: snapshot.displayID,
                        frame: snapshot.frame,
                        scale: snapshot.scale,
                        image: image
                    )
                }
            }
            var tiles: [DisplayCaptureTile] = []
            for try await tile in group {
                tiles.append(tile)
            }
            return tiles
        }
    }
}
