import CoreGraphics

extension CaptureSession {
    func croppedImage() -> CGImage? {
        sdrCroppedImage()
    }

    /// Explicit SDR crop path for OCR, barcode, color picking, pins, and SDR exports. Preserves existing
    /// renderContentRegion, history replay, MultiScreenStitcher, and RenderEngine semantics on SDR pixels.
    func sdrCroppedImage() -> CGImage? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        if selectionView.isContentZoomed {
            return selectionView.renderContentCroppedImage()
        }
        let context = coordinateContext
        if let replay = context.replayState {
            let relativeAnnotations = selectionView.annotations.map {
                AnnotationEditing.translated($0, by: CGPoint(x: -replay.baseRect.minX, y: -replay.baseRect.minY))
            }
            return RenderEngine.render(
                image: replay.entry.croppedBaseImage,
                pixelRect: context.pixelCropRect(for: local),
                screenSize: replay.baseRect.size,
                annotations: relativeAnnotations,
                exportStyle: selectionView.activeExportStyle
            )
        }
        if let layout = context.multiScreenLayout {
            return MultiScreenStitcher.render(
                selectionGlobalRect: context.globalRect(fromPrimaryLocal: local),
                layout: layout,
                annotationsInPrimaryLocal: selectionView.annotations,
                exportStyle: selectionView.activeExportStyle
            )
        }
        return RenderEngine.render(
            image: image,
            pixelRect: context.pixelCropRect(for: local),
            screenSize: screenFrame.size,
            annotations: selectionView.annotations,
            exportStyle: selectionView.activeExportStyle
        )
    }

    private struct HDRCropSource {
        let image: CGImage
        let pixelRect: CGRect
        let sourceHeadroom: Float
    }

    /// Builds an immutable Sendable export snapshot. Must be called on MainActor before overlays hide for SavePanel.
    /// For a selection fully inside one multi-screen tile, HDR geometry is tile-local (never MultiScreenStitcher).
    func makeExportSourceSnapshot(preferHDRHEIC: Bool) -> CaptureExportSourceSnapshot? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection,
              let sdrCropped = sdrCroppedImage()
        else { return nil }
        let globalRect = coordinateContext.globalRect(fromPrimaryLocal: local)
        let crosses: Bool
        let source: HDRCropSource?
        if let layout = multiScreenLayout {
            (crosses, source) = multiScreenHDRSource(layout: layout, globalRect: globalRect)
        } else {
            crosses = false
            source = singleScreenHDRSource(localRect: local)
        }
        return CaptureExportSourceSnapshot(
            sdrImage: sdrCropped,
            hdrImage: source?.image,
            hdrPixelRect: source?.pixelRect ?? .zero,
            sourceHeadroom: source?.sourceHeadroom ?? 1,
            hdrAvailableForDecision: source != nil || crosses && hasAnySessionHDR,
            mode: hdrCaptureMode,
            hasAnnotations: !selectionView.annotations.isEmpty,
            isExportStyleDefault: selectionView.activeExportStyle.isDefault,
            isContentZoomed: selectionView.isContentZoomed,
            isReplayBakedBase: selectionView.replayState != nil,
            selectionCrossesStitchedTiles: crosses,
            preferHDRHEIC: preferHDRHEIC
        )
    }

    private var hasAnySessionHDR: Bool {
        capturedHDRFrames.values.contains { $0.hdrImage != nil }
    }

    private func multiScreenHDRSource(
        layout: MultiScreenLayout,
        globalRect: CGRect
    ) -> (crosses: Bool, source: HDRCropSource?) {
        let containedTile = layout.tiles.first { tile in
            HDRExportDecision.singleTilePixelCrop(
                globalSelectionRect: globalRect,
                tileFrame: tile.frame,
                imagePixelSize: CGSize(width: tile.image.width, height: tile.image.height)
            ) != nil
        }
        guard let tile = containedTile else { return (true, nil) }
        guard let frame = capturedHDRFrames[tile.displayID], let hdr = frame.hdrImage,
              let hdrCrop = HDRExportDecision.singleTilePixelCrop(
                  globalSelectionRect: globalRect,
                  tileFrame: tile.frame,
                  imagePixelSize: CGSize(width: hdr.width, height: hdr.height)
              )
        else { return (false, nil) }
        return (false, HDRCropSource(image: hdr, pixelRect: hdrCrop, sourceHeadroom: frame.sourceHeadroom))
    }

    private func singleScreenHDRSource(localRect: CGRect) -> HDRCropSource? {
        guard let frame = capturedHDRFrames.values.first, let hdr = frame.hdrImage else { return nil }
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: localRect,
            screenSize: screenFrame.size,
            imagePixelSize: CGSize(width: hdr.width, height: hdr.height)
        )
        guard pixelRect.width >= 1, pixelRect.height >= 1 else { return nil }
        return HDRCropSource(image: hdr, pixelRect: pixelRect, sourceHeadroom: frame.sourceHeadroom)
    }
}
