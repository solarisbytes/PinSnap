import AppKit

struct LiveCaptureDraft {
    let selectionRect: CGRect?
    let history: AnnotationHistory
    let selectedAnnotationID: UUID?
    let exportStyle: ExportStyle
    var contentSourceRect: CGRect?
}

@MainActor
final class CaptureHistoryReplayState {
    let index: Int
    let entry: CaptureHistoryEntry
    let baseRect: CGRect
    let baseImageNS: NSImage
    let patchCache = EffectPatchCache()
    let liveDraft: LiveCaptureDraft

    init(
        index: Int,
        entry: CaptureHistoryEntry,
        baseRect: CGRect,
        liveDraft: LiveCaptureDraft
    ) {
        self.index = index
        self.entry = entry
        self.baseRect = baseRect
        baseImageNS = NSImage(cgImage: entry.croppedBaseImage, size: baseRect.size)
        self.liveDraft = liveDraft
    }
}

extension SelectionView {
    var isReplayingHistory: Bool { replayState != nil }

    var interactionBounds: CGRect {
        if let replay = replayState { return replay.baseRect }
        if let layout = multiScreenLayout { return layout.virtualBoundsInPrimarySpace }
        return bounds
    }

    /// `,` switches to the previous capture history entry (shows only a brief hint when none exists).
    func stepHistoryBackward() {
        guard activeTextField == nil, !isInlineBarActive, dragMode == nil else { return }
        guard let store = historyStore, !store.isEmpty else {
            showHint(L10n.tr("selection.history.none"), duration: 1.2)
            return
        }
        commitPendingOpacityChangeIfNeeded()
        if let current = replayState {
            guard current.index > 0 else {
                showHint(L10n.format("selection.history.earliest", store.count), duration: 1.2)
                return
            }
            enterHistoryReplay(
                index: current.index - 1,
                entry: store.entries[current.index - 1],
                liveDraft: current.liveDraft
            )
        } else {
            let liveDraft = LiveCaptureDraft(
                selectionRect: selectionRect,
                history: history,
                selectedAnnotationID: selectedAnnotationID,
                exportStyle: activeExportStyle,
                contentSourceRect: contentSourceRect
            )
            let lastIndex = store.count - 1
            enterHistoryReplay(index: lastIndex, entry: store.entries[lastIndex], liveDraft: liveDraft)
        }
    }

    /// `.` switches to the next capture history entry; past the newest entry, returns to the live capture.
    func stepHistoryForward() {
        guard activeTextField == nil, !isInlineBarActive, dragMode == nil else { return }
        guard let store = historyStore, let current = replayState else {
            showHint(L10n.tr("selection.history.latest"), duration: 1.2)
            return
        }
        commitPendingOpacityChangeIfNeeded()
        let nextIndex = current.index + 1
        if nextIndex < store.count {
            enterHistoryReplay(index: nextIndex, entry: store.entries[nextIndex], liveDraft: current.liveDraft)
        } else {
            exitHistoryReplay(restoring: current.liveDraft)
        }
    }

    private func enterHistoryReplay(index: Int, entry: CaptureHistoryEntry, liveDraft: LiveCaptureDraft) {
        let baseRect = CaptureHistoryLayout.replayRect(for: entry.localSelectionRect, in: bounds)
        let origW = max(entry.localSelectionRect.width, 0.0001)
        let origH = max(entry.localSelectionRect.height, 0.0001)
        let scaleX = baseRect.width / origW
        let scaleY = baseRect.height / origH
        let restoredAnnotations = entry.relativeAnnotations.map {
            AnnotationEditing.scaledAndTranslated($0, scaleX: scaleX, scaleY: scaleY, offset: baseRect.origin)
        }
        replayState = CaptureHistoryReplayState(
            index: index,
            entry: entry,
            baseRect: baseRect,
            liveDraft: liveDraft
        )
        contentSourceRect = nil
        contentPatchCache = nil
        selectionRect = baseRect
        history = AnnotationHistory(initialAnnotations: restoredAnnotations)
        selectedAnnotationID = nil
        hoveredAnnotationID = nil
        pendingSelectAnnotationID = nil
        hoveredSnapRect = nil
        syncAfterReplayTransition(exportStyle: entry.exportStyle)
        let count = historyStore?.count ?? 0
        showHint(L10n.format("selection.history.position", index + 1, count), duration: 1.4)
    }

    private func exitHistoryReplay(restoring liveDraft: LiveCaptureDraft) {
        replayState = nil
        selectionRect = liveDraft.selectionRect
        contentSourceRect = liveDraft.contentSourceRect
        history = liveDraft.history
        selectedAnnotationID = liveDraft.selectedAnnotationID
        syncAfterReplayTransition(exportStyle: liveDraft.exportStyle)
        showHint(L10n.tr("selection.history.returned"), duration: 1.2)
    }

    private func syncAfterReplayTransition(exportStyle: ExportStyle) {
        activeExportStyle = exportStyle
        toolbarView.isExportStyleEnabled = !exportStyle.isDefault
        magnifierPixelOffsetX = 0
        magnifierPixelOffsetY = 0
        syncSessionHistoryState()
        layoutToolbar()
        refreshVisibleMagnifierAfterContextChange()
        needsDisplay = true
    }
}
