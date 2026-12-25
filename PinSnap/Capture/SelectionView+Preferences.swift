import AppKit

extension SelectionView {
    func loadInitialPreferences() {
        guard let store = preferencesStore else { return }
        applyPreferences(store.load())
    }

    func applyPreferences(_ prefs: CapturePreferences) {
        activeColorFormat = prefs.colorFormat
        activeColor = prefs.annotationColor
        activeLineWidth = prefs.lineWidth
        activeFontSize = prefs.fontSize
        activeOpacity = prefs.opacity
        activeHighlighterOpacity = prefs.highlighterOpacity
        activeLineStyle = prefs.lineStyle
        activeArrowStyle = prefs.arrowStyle
        activeShapeFilled = prefs.shapeFilled
        activeTextBackgroundEnabled = prefs.textBackgroundEnabled
        activeTextStrokeEnabled = prefs.textStrokeEnabled
        activeMagnifierShape = prefs.magnifierShape
        activeMagnifierFactor = prefs.magnifierFactor
        activeMagnifierConnectorEnabled = prefs.magnifierConnectorEnabled
        activeExportStyle = prefs.exportStyleEnabled ? .cardPreset : .none
        sizeUnit = prefs.sizeUnit

        magnifierView.colorFormat = activeColorFormat
        toolbarView.selectedColor = activeColor
        toolbarView.selectedLineWidth = activeLineWidth
        toolbarView.selectedFontSize = activeFontSize
        toolbarView.selectedOpacity = activeTool == .highlighter ? activeHighlighterOpacity : activeOpacity
        toolbarView.selectedLineStyle = activeLineStyle
        toolbarView.selectedArrowStyle = activeArrowStyle
        toolbarView.isShapeFilled = activeShapeFilled
        toolbarView.isTextBackgroundEnabled = activeTextBackgroundEnabled
        toolbarView.isTextStrokeEnabled = activeTextStrokeEnabled
        toolbarView.selectedMagnifierShape = activeMagnifierShape
        toolbarView.selectedMagnifierFactor = activeMagnifierFactor
        toolbarView.isMagnifierConnectorEnabled = activeMagnifierConnectorEnabled
        toolbarView.isExportStyleEnabled = prefs.exportStyleEnabled
        toolbarView.selectedSizeUnit = sizeUnit
    }

    func currentPreferences() -> CapturePreferences {
        let exportStyle = replayState?.liveDraft.exportStyle ?? activeExportStyle
        return CapturePreferences(
            colorFormat: activeColorFormat,
            annotationColor: activeColor,
            lineWidth: activeLineWidth,
            fontSize: activeFontSize,
            opacity: activeOpacity,
            highlighterOpacity: activeHighlighterOpacity,
            lineStyle: activeLineStyle,
            arrowStyle: activeArrowStyle,
            shapeFilled: activeShapeFilled,
            textBackgroundEnabled: activeTextBackgroundEnabled,
            textStrokeEnabled: activeTextStrokeEnabled,
            magnifierShape: activeMagnifierShape,
            magnifierFactor: activeMagnifierFactor,
            magnifierConnectorEnabled: activeMagnifierConnectorEnabled,
            exportStyleEnabled: !exportStyle.isDefault,
            sizeUnit: sizeUnit
        )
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

    func activeMagnifierSourceOverride() -> (image: CGImage, originRect: CGRect)? {
        if let replay = replayState {
            return (replay.entry.croppedBaseImage, replay.baseRect)
        }
        if let layout = multiScreenLayout, let cursor = lastMagnifierCursorPoint {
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
        guard activeTextField == nil else {
            super.scrollWheel(with: event)
            return
        }
        let targetTool = selectedAnnotation.map { AnnotationEditing.tool(for: $0) } ?? activeTool
        guard targetTool.usesOpacity else {
            super.scrollWheel(with: event)
            return
        }
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.008 : event.scrollingDeltaY * 0.05
        let hasDelta = abs(rawDelta) > 0.001
        guard let selected = selectedAnnotation else {
            guard hasDelta else { return }
            adjustDefaultOpacity(delta: rawDelta, for: targetTool)
            return
        }
        guard hasDelta || event.phase == .ended || event.phase == .cancelled else { return }
        if opacityScrollBaseline == nil {
            opacityScrollBaseline = history.annotations
        }
        if hasDelta {
            let nextOpacity = clampedOpacity(selected.opacity + rawDelta)
            toolbarView.selectedOpacity = nextOpacity
            history.previewReplace(
                id: selected.id,
                with: AnnotationEditing.updatedStyle(selected, opacity: nextOpacity)
            )
            showOpacityHint(nextOpacity)
            needsDisplay = true
        }
        scheduleOpacityScrollCommit(for: event)
    }

    private func adjustDefaultOpacity(delta: CGFloat, for targetTool: AnnotationTool) {
        if targetTool == .highlighter {
            activeHighlighterOpacity = AnnotationEditing.clampedOpacity(activeHighlighterOpacity + delta)
            toolbarView.selectedOpacity = activeHighlighterOpacity
            showOpacityHint(activeHighlighterOpacity)
        } else {
            activeOpacity = AnnotationEditing.clampedOpacity(activeOpacity + delta)
            toolbarView.selectedOpacity = activeOpacity
            showOpacityHint(activeOpacity)
        }
        persistCurrentPreferences()
    }

    private func clampedOpacity(_ value: CGFloat) -> CGFloat {
        AnnotationEditing.clampedOpacity(value)
    }

    private func showOpacityHint(_ opacity: CGFloat) {
        showHint(L10n.format("selection.hint.opacity", Int((opacity * 100).rounded())), duration: 0.9)
    }

    private func scheduleOpacityScrollCommit(for event: NSEvent) {
        opacityScrollCommitWorkItem?.cancel()
        opacityScrollCommitWorkItem = nil
        if event.phase == .ended || event.phase == .cancelled {
            commitPendingOpacityChangeIfNeeded()
            return
        }
        let workItem = DispatchWorkItem { [weak self] in
            self?.commitPendingOpacityChangeIfNeeded()
        }
        opacityScrollCommitWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
    }
}
