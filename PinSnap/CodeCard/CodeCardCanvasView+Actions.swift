import AppKit

extension CodeCardCanvasView {
    func applyVisualStyling(forceTypography: Bool = false) {
        let style = currentDocument.style
        let theme = style.theme
        let windowBG = style.windowChromeStyle.resolvedWindowBackground(for: theme)
        let titleColor = style.windowChromeStyle.resolvedTitleTextColor(for: theme)
        let borderColor = style.windowChromeStyle.resolvedBorderColor(for: theme)

        let safeCornerRadius = CodeCardStyle.clampedCornerRadius(style.cornerRadius)
        backgroundFrame.style = style
        shellView.layer?.cornerRadius = safeCornerRadius
        shellView.layer?.backgroundColor = windowBG.cgColor
        shellView.layer?.borderColor = borderColor.cgColor
        trafficLightsView.isHidden = !style.showTrafficLights

        titleField.textColor = titleColor.nsColor
        let placeholderAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: titleColor.nsColor.withAlphaComponent(0.42)
        ]
        titleField.placeholderAttributedString = NSAttributedString(
            string: L10n.tr("codeCard.title.inlinePlaceholder"),
            attributes: placeholderAttrs
        )

        CodeCardSyntaxStyler.apply(
            to: textView,
            document: currentDocument,
            gutterView: gutterView,
            shellView: shellView,
            forceTypography: forceTypography
        )
    }

    func updateCanvasGeometry() {
        guard !isUpdatingGeometry else { return }
        isUpdatingGeometry = true
        defer { isUpdatingGeometry = false }

        let metrics = CodeCardLayout.compute(document: currentDocument)
        layoutCard(
            cardWidth: metrics.cardRect.width,
            gutterWidth: metrics.gutterWidth,
            codeInsetX: metrics.codeInsetX,
            lineHeight: metrics.lineHeight,
            preserveCenterScroll: false
        )
    }

    private func setFrameIfChanged(_ view: NSView, to newFrame: NSRect) -> Bool {
        let old = view.frame
        let changed = abs(old.origin.x - newFrame.origin.x) > 0.5
            || abs(old.origin.y - newFrame.origin.y) > 0.5
            || abs(old.size.width - newFrame.size.width) > 0.5
            || abs(old.size.height - newFrame.size.height) > 0.5
        if changed {
            view.frame = newFrame
        }
        return changed
    }

    // swiftlint:disable:next function_parameter_count
    private func positionCardViews(
        margin: CGFloat,
        cardWidth: CGFloat,
        cardHeight: CGFloat,
        titleBarHeight: CGFloat,
        gutterWidth: CGFloat,
        codeInsetX: CGFloat,
        textWidth: CGFloat,
        codeHeight: CGFloat,
        preserveCenterScroll: Bool = false
    ) {
        let oldCardCenterX = backgroundFrame.frame.minX + backgroundFrame.cardRect.midX
        let frameSize = NSSize(width: cardWidth + margin * 2, height: cardHeight + margin * 2)
        let visibleSize = scrollView.contentView.bounds.size
        let stagePadding: CGFloat = 28
        let stageWidth = max(visibleSize.width, frameSize.width + stagePadding * 2)
        let minStageH = max(120, visibleSize.height - scrollView.contentInsets.top - scrollView.contentInsets.bottom)
        let stageHeight = max(minStageH, frameSize.height + stagePadding * 2)
        _ = setFrameIfChanged(stageView, to: NSRect(x: 0, y: 0, width: stageWidth, height: stageHeight))
        let bgOrigin = NSPoint(
            x: floor((stageWidth - frameSize.width) * 0.5),
            y: floor((stageHeight - frameSize.height) * 0.5)
        )
        let bgChanged = setFrameIfChanged(backgroundFrame, to: NSRect(origin: bgOrigin, size: frameSize))
        positionResizeHandles(around: NSRect(origin: bgOrigin, size: frameSize))
        if preserveCenterScroll, backgroundFrame.cardRect.width > 0 {
            compensateScrollForWidthResize(
                oldCardCenterX: oldCardCenterX,
                newCardCenterX: bgOrigin.x + margin + cardWidth * 0.5,
                stageWidth: stageWidth,
                visibleWidth: visibleSize.width
            )
        }
        let cardRect = NSRect(x: margin, y: margin, width: cardWidth, height: cardHeight)
        _ = setFrameIfChanged(shellView, to: cardRect)
        let cardRectChanged = backgroundFrame.cardRect != cardRect
        if cardRectChanged { backgroundFrame.cardRect = cardRect }
        if bgChanged || cardRectChanged { backgroundFrame.needsDisplay = true }

        let lightsMetrics = CodeCardTrafficLightsMetrics.self
        let lightsFrame = NSRect(
            x: lightsMetrics.leadingInset,
            y: (titleBarHeight - lightsMetrics.diameter) * 0.5,
            width: lightsMetrics.totalWidth,
            height: lightsMetrics.diameter
        )
        _ = setFrameIfChanged(trafficLightsView, to: lightsFrame)
        let titleLeft: CGFloat = currentDocument.style.showTrafficLights ? lightsMetrics.titleInset : 20
        let titleH = min(18, max(14, titleBarHeight - 2))
        let titleFrame = NSRect(
            x: titleLeft, y: (titleBarHeight - titleH) * 0.5, width: max(80, cardWidth - titleLeft * 2), height: titleH
        )
        _ = setFrameIfChanged(titleField, to: titleFrame)
        let codeY = titleBarHeight + CodeCardLayout.codeTopPadding
        gutterView.isHidden = gutterWidth <= 0
        if setFrameIfChanged(gutterView, to: NSRect(x: 0, y: codeY, width: gutterWidth, height: codeHeight)) {
            gutterView.needsDisplay = true
        }
        if setFrameIfChanged(textView, to: NSRect(x: codeInsetX, y: codeY, width: textWidth, height: codeHeight)) {
            textView.needsDisplay = true
        }
        shellView.needsDisplay = true
    }

    private func positionResizeHandles(around frame: NSRect) {
        let handleWidth: CGFloat = 18
        _ = setFrameIfChanged(
            leftResizeHandle,
            to: NSRect(x: frame.minX - handleWidth, y: frame.minY, width: handleWidth, height: frame.height)
        )
        _ = setFrameIfChanged(
            rightResizeHandle,
            to: NSRect(x: frame.maxX, y: frame.minY, width: handleWidth, height: frame.height)
        )
    }

    private func compensateScrollForWidthResize(
        oldCardCenterX: CGFloat,
        newCardCenterX: CGFloat,
        stageWidth: CGFloat,
        visibleWidth: CGFloat
    ) {
        let deltaCenterX = newCardCenterX - oldCardCenterX
        let maxScrollX = max(0, stageWidth - visibleWidth)
        let currentOrigin = scrollView.contentView.bounds.origin
        let targetOriginX = min(max(currentOrigin.x + deltaCenterX, 0), maxScrollX)
        if abs(targetOriginX - currentOrigin.x) > 0.01 {
            scrollView.contentView.scroll(to: NSPoint(x: targetOriginX, y: currentOrigin.y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    func measureEditorHeight(lineHeight: CGFloat) -> CGFloat {
        guard let layoutManager = textView.layoutManager, let textContainer = textView.textContainer else {
            return lineHeight
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer).height
        let lineCount = max(1, CodeCardDocument.splitLines(textView.string).count)
        return max(used, CGFloat(lineCount) * lineHeight)
    }

    func updateDiffBannerVisibility() {
        let shouldShow = !dismissedDiffBanner
            && !currentDocument.annotations.hasAnyDiffLines
            && CodeCardDiffDetector.looksLikeGitDiff(textView.string)
        let wasHidden = diffBanner.isHidden
        diffBanner.isHidden = !shouldShow
        if wasHidden != diffBanner.isHidden {
            onDiffBannerVisibilityChanged?(shouldShow)
        }
    }

    func syncCodeIfChanged(deferVisualUpdate: Bool = false) {
        // Defer annotation shifting, styling, and background renders while IME composition is active.
        guard !textView.hasMarkedText() else { return }
        let updatedCode = textView.string
        guard updatedCode != lastKnownCode else { return }
        if updatedCode.isEmpty { dismissedDiffBanner = false }
        currentDocument.annotations.adjustForTextEdit(oldText: lastKnownCode, newText: updatedCode)
        currentDocument.code = updatedCode
        lastKnownCode = updatedCode
        updateDiffBannerVisibility()
        emitChange(isCodeEdit: true)
        if deferVisualUpdate {
            scheduleDeferredVisualUpdate()
            return
        }
        pendingVisualUpdateTask?.cancel()
        pendingVisualUpdateTask = nil
        performVisualUpdate()
    }

    private func scheduleDeferredVisualUpdate() {
        pendingVisualUpdateTask?.cancel()
        pendingVisualUpdateTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled, !textView.hasMarkedText() else { return }
            pendingVisualUpdateTask = nil
            performVisualUpdate()
        }
    }

    private func performVisualUpdate() {
        isUpdatingProgrammatically = true
        applyVisualStyling()
        isUpdatingProgrammatically = false
        updateCanvasGeometry()
    }

    func syncTitleIfChanged() {
        let updatedTitle = titleField.currentEditor()?.string ?? titleField.stringValue
        guard updatedTitle != lastKnownTitle else { return }
        lastKnownTitle = updatedTitle
        currentDocument.title = updatedTitle
        isUpdatingProgrammatically = true
        applyVisualStyling()
        isUpdatingProgrammatically = false
        updateCanvasGeometry()
        emitChange(isCodeEdit: false)
    }

    func resizeCardWidth(to rawWidth: CGFloat, commit: Bool) {
        let clamped = CodeCardStyle.clampedCustomCardWidth(rawWidth)
        currentDocument.style.customCardWidth = clamped
        if backgroundFrame.cardRect.width > 0 {
            updateGeometryForWidthChange(cardWidth: ceil(clamped))
        } else {
            updateCanvasGeometry()
        }
        if commit {
            onStyleCommitted?(currentDocument.style)
        }
    }

    private func updateGeometryForWidthChange(cardWidth: CGFloat) {
        guard !isUpdatingGeometry else { return }
        isUpdatingGeometry = true
        defer { isUpdatingGeometry = false }

        let gutterWidth = gutterView.isHidden ? 0 : gutterView.frame.width
        let codeInsetX = gutterWidth > 0 ? gutterWidth + 14 : CodeCardLayout.cardHorizontalPadding
        layoutCard(
            cardWidth: cardWidth,
            gutterWidth: gutterWidth,
            codeInsetX: codeInsetX,
            lineHeight: CodeCardLayout.lineHeight(for: currentDocument.style),
            preserveCenterScroll: true
        )
    }

    private func layoutCard(
        cardWidth: CGFloat,
        gutterWidth: CGFloat,
        codeInsetX: CGFloat,
        lineHeight: CGFloat,
        preserveCenterScroll: Bool
    ) {
        let margin = CodeCardLayout.canvasOuterMargin(for: currentDocument.style)
        let titleBarHeight = CodeCardLayout.titleBarHeight(for: currentDocument)
        let textWidth = max(120, cardWidth - codeInsetX - CodeCardLayout.cardHorizontalPadding)
        if let container = textView.textContainer, abs(container.containerSize.width - textWidth) > 0.5 {
            container.containerSize = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        let codeHeight = max(lineHeight, measureEditorHeight(lineHeight: lineHeight))
        let cardHeight = ceil(
            titleBarHeight + CodeCardLayout.codeTopPadding + codeHeight + CodeCardLayout.cardBottomPadding
        )
        positionCardViews(
            margin: margin,
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            titleBarHeight: titleBarHeight,
            gutterWidth: gutterWidth,
            codeInsetX: codeInsetX,
            textWidth: textWidth,
            codeHeight: codeHeight,
            preserveCenterScroll: preserveCenterScroll
        )
    }

    func resetResizeHandles() {
        leftResizeHandle.resetInteractionState()
        rightResizeHandle.resetInteractionState()
    }

    @objc
    func handleClipViewBoundsChanged() {
        leftResizeHandle.needsDisplay = true
        rightResizeHandle.needsDisplay = true
    }

    func resetCustomCardWidth() {
        guard currentDocument.style.customCardWidth != nil else { return }
        currentDocument.style.customCardWidth = nil
        updateCanvasGeometry()
        onStyleCommitted?(currentDocument.style)
    }

    func emitChange(isCodeEdit: Bool) {
        onDocumentChanged?(currentDocument, isCodeEdit)
    }

    func buildAnnotationMenu(for lines: Set<Int>) -> NSMenu {
        menuTargetLines = lines
        let actions = CodeCardAnnotationMenuActions(
            highlight: #selector(menuHighlightClicked),
            blur: #selector(menuBlurClicked),
            diffAdd: #selector(menuDiffAddClicked),
            diffRemove: #selector(menuDiffRemoveClicked),
            toggleDimOthers: #selector(menuToggleDimClicked),
            toggleHideDiffMarkers: #selector(menuToggleHideDiffClicked),
            clear: #selector(menuClearClicked),
            clearAll: #selector(menuClearAllClicked)
        )
        return CodeCardSyntaxStyler.makeContextMenu(
            for: lines,
            annotations: currentDocument.annotations,
            target: self,
            actions: actions
        )
    }

    @objc
    func handleTextStorageEdited(_ notification: Notification) {
        guard !isUpdatingProgrammatically, let storage = notification.object as? NSTextStorage,
              storage.editedMask.contains(.editedCharacters) else { return }
        syncCodeIfChanged(deferVisualUpdate: true)
    }

    @objc
    func handleUndoRedoNotification() {
        guard !isUpdatingProgrammatically else { return }
        syncCodeIfChanged(deferVisualUpdate: true)
        syncTitleIfChanged()
    }

    @objc
    func applyDetectedDiffClicked() {
        let detected = CodeCardDiffDetector.detectDiffLines(in: textView.string)
        currentDocument.annotations.diffAddedLines = detected.added
        currentDocument.annotations.diffRemovedLines = detected.removed
        applyVisualStyling()
        updateDiffBannerVisibility()
        updateCanvasGeometry()
        emitChange(isCodeEdit: false)
    }

    @objc
    func dismissDiffBannerClicked() {
        dismissedDiffBanner = true
        diffBanner.isHidden = true
        onDiffBannerVisibilityChanged?(false)
    }

    @objc
    private func menuHighlightClicked() { applyAnnotationAction(.highlight, lines: menuTargetLines) }
    @objc
    private func menuBlurClicked() { applyAnnotationAction(.blur, lines: menuTargetLines) }
    @objc
    private func menuDiffAddClicked() { applyAnnotationAction(.diffAdded, lines: menuTargetLines) }
    @objc
    private func menuDiffRemoveClicked() { applyAnnotationAction(.diffRemoved, lines: menuTargetLines) }
    @objc
    private func menuToggleDimClicked() { applyAnnotationAction(.toggleDimOthers, lines: menuTargetLines) }
    @objc
    private func menuToggleHideDiffClicked() { applyAnnotationAction(.toggleHideDiffMarkers, lines: menuTargetLines) }
    @objc
    private func menuClearClicked() { applyAnnotationAction(.clear, lines: menuTargetLines) }
    @objc
    private func menuClearAllClicked() { applyAnnotationAction(.clearAll, lines: menuTargetLines) }
}
