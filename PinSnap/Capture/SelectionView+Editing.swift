import AppKit

extension SelectionView {
    func syncToolbarSelectionState() {
        guard let item = selectedAnnotation else {
            toolbarView.inspectedAnnotationTool = nil
            syncSessionToolbarFromActiveState()
            toolbarView.syncSubToolbarForActiveTool(activeTool)
            if dragMode == nil { layoutToolbar() }
            return
        }
        let tool = AnnotationEditing.tool(for: item)
        toolbarView.inspectedAnnotationTool = tool
        sessionApplyItemStyleToToolbar(item, tool: tool)
        if dragMode == nil { layoutToolbar() }
    }

    func layoutToolbar() {
        guard let selection = selectionRect, hasValidSelection, !isInlineBarActive else {
            toolbarView.dismissTransientUI()
            toolbarView.isHidden = true
            return
        }
        // Keep the toolbar and style sub-toolbar visible and frozen while drawing/moving/resizing.
        if dragMode != nil {
            return
        }
        // Set a non-zero size before layout to avoid StackView constraint conflicts in a 0x0 container.
        let toolbarSize = toolbarView.fittingSize
        let anchorPoint = CGPoint(x: selection.midX, y: selection.minY)
        let host = overlayHost(forPrimaryLocalPoint: anchorPoint)
        if toolbarView.superview !== host.view {
            toolbarView.removeFromSuperview()
            host.view.addSubview(toolbarView)
        }
        toolbarHostOriginInPrimaryLocal = host.originInPrimaryLocal
        let selectionInHost = selection.offsetBy(dx: -host.originInPrimaryLocal.x, dy: -host.originInPrimaryLocal.y)
        toolbarView.frame = ToolbarView.preferredFrame(
            toolbarSize: toolbarSize,
            forSelection: selectionInHost,
            in: host.bounds
        )
        toolbarView.layoutSubtreeIfNeeded()
        toolbarView.isHidden = false
        if activeTextField == nil {
            toolbarView.presentInspectedAnnotationSubToolbarIfNeeded()
        }
        toolbarView.repositionSubToolbarIfNeeded()
        notifySceneSync()
    }

    func setupToolbarBindings() {
        toolbarView.isHidden = true
        sessionBindSharedToolbar()
        toolbarView.onSelectAspectRatio = { [weak self] ratio in self?.setAspectRatio(ratio) }
        toolbarView.onToggleSizeUnit = { [weak self] in self?.toggleSizeUnit() }
        toolbarView.onPreferredSizeDidChange = { [weak self] in self?.layoutToolbar() }
        toolbarView.onEditExactSize = { [weak self] in self?.beginExactSizeInput() }
        bindToolbarActions()
        addSubview(toolbarView)
        addSubview(magnifierView)
    }

    private func bindToolbarActions() {
        toolbarView.onOCR = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onOCR?()
        }
        toolbarView.onBarcode = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onBarcode?()
        }
        toolbarView.onToggleExportStyle = { [weak self] in
            guard let self else { return }
            activeExportStyle = toolbarView.isExportStyleEnabled ? .cardPreset : .none
            persistCurrentPreferences()
            showHint(
                toolbarView.isExportStyleEnabled ? L10n.tr("selection.exportStyle.on") : L10n
                    .tr("selection.exportStyle.off"),
                duration: 1.2
            )
        }
        toolbarView.onScrollCapture = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onScrollCapture?()
        }
        toolbarView.onSavePNG = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onSavePNG?()
        }
        toolbarView.onPin = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onPinSelection?()
        }
        toolbarView.onCancel = { [weak self] in self?.onCancel?() }
        toolbarView.onConfirmCopy = { [weak self] in
            self?.commitActiveTextIfNeeded()
            self?.onConfirmCopy?()
        }
    }

    func setAspectRatio(_ newRatio: SelectionAspectRatio) {
        aspectRatio = newRatio
        toolbarView.selectedAspectRatio = aspectRatio
        showHint(L10n.format("selection.hint.aspectRatio", aspectRatio.displayTitle), duration: 1.0)
    }

    func cycleAspectRatio() {
        let all = SelectionAspectRatio.allCases
        let currentIndex = all.firstIndex(of: aspectRatio) ?? 0
        setAspectRatio(all[(currentIndex + 1) % all.count])
    }

    func toggleSizeUnit() {
        sizeUnit = sizeUnit.toggled
        toolbarView.selectedSizeUnit = sizeUnit
        persistCurrentPreferences()
        needsDisplay = true
        showHint(L10n.format("selection.hint.sizeUnit", sizeUnit.rawValue), duration: 1.0)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() {
            return false
        }
        if control === exactSizeWidthField || control === exactSizeHeightField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                commitExactSizeInput()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                cancelExactSizeInput()
                return true
            }
            return false
        }
        return sessionHandleTextCommand(textView: textView, commandSelector: commandSelector)
    }
}
