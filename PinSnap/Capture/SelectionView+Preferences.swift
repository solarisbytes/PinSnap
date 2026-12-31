import AppKit

extension SelectionView {
    func loadInitialPreferences() {
        guard let store = preferencesStore else { return }
        applyPreferences(store.load())
    }

    func applyPreferences(_ prefs: CapturePreferences) {
        annotationState.apply(stylePreferences: prefs)
        activeColorFormat = prefs.colorFormat
        activeExportStyle = prefs.exportStyleEnabled ? .cardPreset : .none
        sizeUnit = prefs.sizeUnit

        magnifierView.colorFormat = activeColorFormat
        syncSessionToolbarFromActiveState()
        toolbarView.isExportStyleEnabled = prefs.exportStyleEnabled
        toolbarView.selectedSizeUnit = sizeUnit
    }

    func currentPreferences() -> CapturePreferences {
        let exportStyle = replayState?.liveDraft.exportStyle ?? activeExportStyle
        let base = preferencesStore?.load() ?? CapturePreferences()
        var prefs = annotationState.merged(stylePreferences: base)
        prefs.colorFormat = activeColorFormat
        prefs.exportStyleEnabled = !exportStyle.isDefault
        prefs.sizeUnit = sizeUnit
        return prefs
    }

    func persistCurrentPreferences() {
        preferencesStore?.save(currentPreferences())
    }

    func resetStylePreferences() {
        let next: CapturePreferences
        if let store = preferencesStore {
            next = store.resetAnnotationDefaults()
        } else {
            var defaults = CapturePreferences.default
            defaults.colorFormat = activeColorFormat
            next = defaults
        }
        applyPreferences(next)
        sessionApplyResetDefaultsToSelectionIfNeeded()
        if dragMode == nil { layoutToolbar() }
        needsDisplay = true
        showHint(L10n.tr("selection.hint.resetStyle"), duration: 1.4)
    }

    func cycleColorFormat() {
        activeColorFormat = activeColorFormat.next
        magnifierView.colorFormat = activeColorFormat
        persistCurrentPreferences()
        if let cursor = lastMagnifierCursorPoint, canRefreshMagnifier {
            refreshMagnifier(at: cursor)
        }
        showHint(L10n.format("selection.hint.colorFormat", activeColorFormat.shortLabel), duration: 1.1)
    }

    var canRefreshMagnifier: Bool {
        isMagnifierEnabled && activeTextField == nil && !isInlineBarActive && dragMode == nil
    }

    func nudgeMagnifier(dx: Int, dy: Int) {
        guard selectionRect == nil, canRefreshMagnifier else { return }
        let basePoint = resolvedMagnifierCursorPoint()
        lastMagnifierCursorPoint = basePoint
        magnifierPixelOffsetX += dx
        magnifierPixelOffsetY += dy
        refreshMagnifier(at: basePoint)
    }

    func refreshVisibleMagnifierAfterContextChange() {
        guard !magnifierView.isHidden, canRefreshMagnifier else {
            magnifierView.isHidden = true
            return
        }
        refreshMagnifier(at: resolvedMagnifierCursorPoint())
    }

    func refreshMagnifier(at cursorPoint: CGPoint) {
        if multiScreenLayout != nil, let secondaryOffsets = onMultiScreenMagnifierSync?(cursorPoint) {
            magnifierPixelOffsetX = secondaryOffsets.offsetX
            magnifierPixelOffsetY = secondaryOffsets.offsetY
            magnifierView.isHidden = true
            return
        }
        magnifierView.canNudgePixel = selectionRect == nil
        let clamped = magnifierView.update(
            forLocalPoint: cursorPoint,
            pixelOffset: (magnifierPixelOffsetX, magnifierPixelOffsetY),
            sourceOverride: activeMagnifierSourceOverride(),
            in: bounds
        )
        magnifierPixelOffsetX = clamped.offsetX
        magnifierPixelOffsetY = clamped.offsetY
    }

    func resolvedMagnifierCursorPoint() -> CGPoint {
        if let lastMagnifierCursorPoint { return lastMagnifierCursorPoint }
        if let windowPoint = window?.mouseLocationOutsideOfEventStream {
            return convert(windowPoint, from: nil)
        }
        return CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func activeMagnifierSourceOverride(for point: CGPoint? = nil) -> (image: CGImage, originRect: CGRect)? {
        if let replay = replayState {
            return (replay.entry.croppedBaseImage, replay.baseRect)
        }
        if let layout = multiScreenLayout, let cursor = point ?? lastMagnifierCursorPoint {
            let globalCursor = CGPoint(x: cursor.x + layout.primaryFrame.minX, y: cursor.y + layout.primaryFrame.minY)
            if let tile = layout.tile(containingGlobalPoint: globalCursor) {
                let localOrigin = CGPoint(
                    x: tile.frame.minX - layout.primaryFrame.minX,
                    y: tile.frame.minY - layout.primaryFrame.minY
                )
                return (tile.image, CGRect(origin: localOrigin, size: tile.frame.size))
            }
        }
        return nil
    }

    override func scrollWheel(with event: NSEvent) {
        if handleContentZoomScroll(with: event) { return }
        if sessionHandleOpacityScrollWheel(with: event) { return }
        super.scrollWheel(with: event)
    }
}
