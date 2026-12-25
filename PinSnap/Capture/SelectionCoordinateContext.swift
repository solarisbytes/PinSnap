import CoreGraphics

/// Unifies selection coordinates and cropping calculations across single-screen, cross-screen, and history replay
/// modes.
/// All methods depend only on the current session context, preventing duplicated caller branching and pixel-contract
/// drift.
@MainActor
struct SelectionCoordinateContext {
    let screenFrame: CGRect
    let imagePixelSize: CGSize
    let replayState: CaptureHistoryReplayState?
    let multiScreenLayout: MultiScreenLayout?

    init(
        screenFrame: CGRect,
        imagePixelSize: CGSize,
        replayState: CaptureHistoryReplayState? = nil,
        multiScreenLayout: MultiScreenLayout? = nil
    ) {
        self.screenFrame = screenFrame
        self.imagePixelSize = imagePixelSize
        self.replayState = replayState
        self.multiScreenLayout = multiScreenLayout
    }

    var activeScreenSize: CGSize {
        replayState?.baseRect.size ?? screenFrame.size
    }

    var activePixelSize: CGSize {
        guard let replay = replayState else { return imagePixelSize }
        return CGSize(
            width: replay.entry.croppedBaseImage.width,
            height: replay.entry.croppedBaseImage.height
        )
    }

    func globalRect(fromPrimaryLocal rect: CGRect) -> CGRect {
        if let layout = multiScreenLayout, replayState == nil {
            return layout.globalRect(fromPrimaryLocal: rect)
        }
        return CoordinateConverter.globalAppKitRect(fromLocal: rect, screenFrame: screenFrame)
    }

    func pixelCropSize(for localSelection: CGRect) -> CGSize {
        if let layout = multiScreenLayout, replayState == nil {
            return layout.pixelDimensions(forGlobalRect: layout.globalRect(fromPrimaryLocal: localSelection))
        }
        return pixelCropRect(for: localSelection).size
    }

    func pixelCropRect(for localSelection: CGRect) -> CGRect {
        if let replay = replayState {
            let relativeSelection = CGRect(
                x: localSelection.minX - replay.baseRect.minX,
                y: localSelection.minY - replay.baseRect.minY,
                width: localSelection.width,
                height: localSelection.height
            )
            return CoordinateConverter.pixelCropRect(
                forLocalAppKit: relativeSelection,
                screenSize: replay.baseRect.size,
                imagePixelSize: activePixelSize
            )
        }
        return CoordinateConverter.pixelCropRect(
            forLocalAppKit: localSelection,
            screenSize: screenFrame.size,
            imagePixelSize: imagePixelSize
        )
    }

    func pixelScale(for localSelection: CGRect?) -> CGSize {
        if multiScreenLayout != nil, replayState == nil {
            if let local = localSelection, local.width > 0, local.height > 0 {
                let pixels = pixelCropSize(for: local)
                return CGSize(width: pixels.width / local.width, height: pixels.height / local.height)
            }
        }
        let activeScreen = activeScreenSize
        let activePixels = activePixelSize
        return CGSize(
            width: activePixels.width / max(activeScreen.width, 1),
            height: activePixels.height / max(activeScreen.height, 1)
        )
    }

    func pointDelta(
        forPixelDelta pixels: CGFloat,
        selection: CGRect?,
        selectionIsValid: Bool
    ) -> CGSize {
        let reference: (screen: CGSize, pixels: CGSize) = if multiScreenLayout != nil, replayState == nil {
            if selectionIsValid, let local = selection, local.width > 0, local.height > 0 {
                (local.size, pixelCropSize(for: local))
            } else {
                (activeScreenSize, activePixelSize)
            }
        } else {
            (activeScreenSize, activePixelSize)
        }
        return CGSize(
            width: CoordinateConverter.pointDelta(
                forPixelDelta: pixels,
                imagePixels: reference.pixels.width,
                screenPoints: reference.screen.width
            ),
            height: CoordinateConverter.pointDelta(
                forPixelDelta: pixels,
                imagePixels: reference.pixels.height,
                screenPoints: reference.screen.height
            )
        )
    }

    func minSelectionPointSize() -> CGSize {
        minSelectionPointSize(for: nil, selectionIsValid: false)
    }

    func minSelectionPointSize(
        for localSelection: CGRect?,
        selectionIsValid: Bool
    ) -> CGSize {
        if selectionIsValid, let localSelection {
            return pointDelta(
                forPixelDelta: 2,
                selection: localSelection,
                selectionIsValid: true
            )
        }
        let activeScreen = activeScreenSize
        let activePixels = activePixelSize
        return CGSize(
            width: CoordinateConverter.pointDelta(
                forPixelDelta: 2,
                imagePixels: activePixels.width,
                screenPoints: activeScreen.width
            ),
            height: CoordinateConverter.pointDelta(
                forPixelDelta: 2,
                imagePixels: activePixels.height,
                screenPoints: activeScreen.height
            )
        )
    }
}
