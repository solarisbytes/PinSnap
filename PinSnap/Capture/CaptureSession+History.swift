import AppKit

extension CaptureSession {
    func handleScrollCaptureTrigger() {
        guard !selectionView.isReplayingHistory else {
            selectionView.showHint(L10n.tr("capture.scroll.replayUnsupported"))
            return
        }
        if let layout = multiScreenLayout, let local = selectionView.selectionRect {
            let global = layout.globalRect(fromPrimaryLocal: local)
            if layout.singleContainingTile(forGlobalRect: global) == nil {
                selectionView.showHint(L10n.tr("capture.scroll.multiScreenNotSingle"))
                return
            }
        }
        selectionView.resetContentZoom()
        triggerSelectionAction { session in
            if let onRequestScrollCapture = session.onRequestScrollCapture {
                onRequestScrollCapture(session)
            } else {
                session.finish(reason: .scrollCapture)
            }
        }
    }

    func handleRecordScreenTrigger() {
        guard selectionView.isRecordingActiveProvider?() != true else {
            selectionView.showHint(L10n.tr("record.hint.alreadyRecording"))
            selectionView.onRecordingActiveCaptureBlocked?()
            return
        }
        guard !selectionView.isReplayingHistory else {
            selectionView.showHint(L10n.tr("record.error.replayUnsupported"))
            return
        }
        if let layout = multiScreenLayout, let local = selectionView.selectionRect {
            let global = layout.globalRect(fromPrimaryLocal: local)
            if layout.singleContainingTile(forGlobalRect: global) == nil {
                selectionView.showHint(L10n.tr("record.error.multiScreen"))
                return
            }
        }
        selectionView.resetContentZoom()
        triggerSelectionAction { session in
            session.finish(reason: .recordScreen)
        }
    }

    /// Builds an in-memory history entry (stores only the annotation-free cropped base image and annotations in
    /// relative selection coordinates).
    func makeHistoryEntry() -> CaptureHistoryEntry? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        let context = coordinateContext
        let croppedBase: CGImage? = if selectionView.isContentZoomed {
            selectionView.renderContentBaseImage()
        } else if let replay = context.replayState {
            RenderEngine.renderCrop(
                image: replay.entry.croppedBaseImage,
                pixelRect: context.pixelCropRect(for: local)
            )
        } else if let layout = context.multiScreenLayout {
            MultiScreenStitcher.render(
                selectionGlobalRect: context.globalRect(fromPrimaryLocal: local),
                layout: layout,
                annotationsInPrimaryLocal: [],
                exportStyle: .none
            )
        } else {
            RenderEngine.renderCrop(
                image: image,
                pixelRect: context.pixelCropRect(for: local)
            )
        }
        guard let croppedBase else { return nil }
        let relativeAnnotations = selectionView.isContentZoomed
            ? selectionView.contentSelectionRelativeAnnotations()
            : selectionView.annotations.map {
                AnnotationEditing.translated($0, by: CGPoint(x: -local.minX, y: -local.minY))
            }
        let globalRect = coordinateContext.globalRect(fromPrimaryLocal: local)
        return CaptureHistoryEntry(
            croppedBaseImage: croppedBase,
            localSelectionRect: local,
            globalSelectionRect: globalRect,
            relativeAnnotations: relativeAnnotations,
            exportStyle: selectionView.activeExportStyle
        )
    }
}
