import AppKit

extension CaptureManager {
    /// Captures immutable display and selection geometry for recording before CaptureSession's overlays tear down.
    func makeRecordScreenRequest(
        from session: CaptureSession,
        displayID: CGDirectDisplayID?
    ) -> RecordScreenRequest? {
        guard let localRect = session.selectionView.selectionRect,
              session.selectionView.hasValidSelection else { return nil }
        let context = session.coordinateContext
        let globalRect = context.globalRect(fromPrimaryLocal: localRect)
        let tileFrame: CGRect
        let tileLocalRect: CGRect
        let screenPixelSize: CGSize
        let resolvedDisplayID: CGDirectDisplayID

        if let layout = context.multiScreenLayout {
            guard let tile = layout.singleContainingTile(forGlobalRect: globalRect) else { return nil }
            tileFrame = tile.frame
            tileLocalRect = CoordinateConverter.localAppKitRect(fromGlobal: globalRect, screenFrame: tile.frame)
            screenPixelSize = CGSize(width: tile.image.width, height: tile.image.height)
            resolvedDisplayID = tile.displayID
        } else {
            guard let displayID else { return nil }
            tileFrame = session.screenFrame
            tileLocalRect = localRect
            screenPixelSize = CGSize(width: session.image.width, height: session.image.height)
            resolvedDisplayID = displayID
        }

        let matchingScreen = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                == resolvedDisplayID
        }
        var overlayNumbers = session.overlayWindows.map(\.windowNumber).filter { $0 > 0 }
        let tooltipNumber = session.selectionView.toolbarView.tooltipController.panel?.windowNumber ?? 0
        if tooltipNumber > 0 { overlayNumbers.append(tooltipNumber) }
        return RecordScreenRequest(
            displayID: resolvedDisplayID,
            screenFrame: tileFrame,
            visibleFrame: matchingScreen?.visibleFrame ?? tileFrame,
            localSelectionRect: tileLocalRect,
            globalSelectionRect: globalRect,
            screenPixelSize: screenPixelSize,
            overlayWindowNumbers: overlayNumbers
        )
    }
}
