import AppKit

extension CaptureSession {
    func handleScrollCaptureTrigger() {
        guard !selectionView.isReplayingHistory else {
            selectionView.showHint("历史回放不支持滚动长截图，请按 . 返回当前截图")
            return
        }
        if let layout = multiScreenLayout, let local = selectionView.selectionRect {
            let global = layout.globalRect(fromPrimaryLocal: local)
            if layout.singleContainingTile(forGlobalRect: global) == nil {
                selectionView.showHint("滚动长截图选区需完整位于单块显示器内")
                return
            }
        }
        triggerSelectionAction { session in
            if let onRequestScrollCapture = session.onRequestScrollCapture {
                onRequestScrollCapture(session)
            } else {
                session.finish(reason: .scrollCapture)
            }
        }
    }

    /// 生成可入栈的内存历史条目（仅保存无标注独立裁剪底图与相对选区坐标的标注列表）。
    func makeHistoryEntry() -> CaptureHistoryEntry? {
        guard let local = selectionView.selectionRect, selectionView.hasValidSelection else { return nil }
        let croppedBase: CGImage? = if let replay = selectionView.replayState {
            cropHistoryReplayBase(replay, localSelection: local)
        } else if let layout = multiScreenLayout {
            MultiScreenStitcher.render(
                selectionGlobalRect: layout.globalRect(fromPrimaryLocal: local),
                layout: layout,
                annotationsInPrimaryLocal: [],
                exportStyle: .none
            )
        } else {
            RenderEngine.renderCrop(
                image: image,
                pixelRect: CoordinateConverter.pixelCropRect(
                    forLocalAppKit: local,
                    screenSize: screenFrame.size,
                    imagePixelSize: CGSize(width: image.width, height: image.height)
                )
            )
        }
        guard let croppedBase else { return nil }
        let relativeAnnotations = selectionView.annotations.map {
            AnnotationEditing.translated($0, by: CGPoint(x: -local.minX, y: -local.minY))
        }
        let globalRect = CoordinateConverter.globalAppKitRect(fromLocal: local, screenFrame: screenFrame)
        return CaptureHistoryEntry(
            croppedBaseImage: croppedBase,
            localSelectionRect: local,
            globalSelectionRect: globalRect,
            relativeAnnotations: relativeAnnotations,
            exportStyle: selectionView.activeExportStyle
        )
    }

    private func cropHistoryReplayBase(_ replay: CaptureHistoryReplayState, localSelection: CGRect) -> CGImage? {
        let relativeSelection = CGRect(
            x: localSelection.minX - replay.baseRect.minX,
            y: localSelection.minY - replay.baseRect.minY,
            width: localSelection.width,
            height: localSelection.height
        )
        let baseImage = replay.entry.croppedBaseImage
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: relativeSelection,
            screenSize: replay.baseRect.size,
            imagePixelSize: CGSize(width: baseImage.width, height: baseImage.height)
        )
        return RenderEngine.renderCrop(image: baseImage, pixelRect: pixelRect)
    }
}
