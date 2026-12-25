import AppKit

extension CodeCardEditorView {
    func updateLanguagePopupTitles(resolved: CodeLanguage) {
        if let autoItem = languagePopup.item(at: 0) {
            if resolved != .auto, resolved != .plainText {
                autoItem.title = "\(CodeLanguage.auto.displayName) (\(resolved.displayName))"
            } else {
                autoItem.title = CodeLanguage.auto.displayName
            }
        }
        if let targetItem = languagePopup.itemArray.first(where: {
            ($0.representedObject as? String) == selectedLanguage.rawValue
        }) {
            languagePopup.select(targetItem)
        }
    }

    func updateDiffBannerVisibility() {
        let shouldShow = !dismissedDiffBanner
            && !currentAnnotations.hasAnyDiffLines
            && CodeCardDiffDetector.looksLikeGitDiff(textView.string)
        diffBanner.isHidden = !shouldShow
        hideDiffCheckbox.isEnabled = currentAnnotations.hasAnyDiffLines || shouldShow
        hideDiffCheckbox.isHidden = !(currentAnnotations.hasAnyDiffLines || shouldShow)
    }

    func syncAnnotationControls() {
        dimCheckbox.state = currentAnnotations.dimUnfocusedLines ? .on : .off
        hideDiffCheckbox.state = currentAnnotations.hideDiffMarkers ? .on : .off
    }

    func syncGutter() {
        gutterView?.annotations = currentAnnotations
        gutterView?.needsDisplay = true
    }

    func syncCodeIfChanged() {
        let updatedCode = textView.string
        guard updatedCode != lastKnownCode else { return }
        if updatedCode.isEmpty { dismissedDiffBanner = false }
        currentAnnotations.adjustForTextEdit(oldText: lastKnownCode, newText: updatedCode)
        lastKnownCode = updatedCode
        syncAnnotationControls()
        updateDiffBannerVisibility()
        syncGutter()
        emitChange(isCodeEdit: true)
    }

    func syncTitleIfChanged() {
        let updatedTitle = currentTitle
        guard updatedTitle != lastKnownTitle else { return }
        lastKnownTitle = updatedTitle
        emitChange(isCodeEdit: false)
    }

    func selectedLineIndices() -> Set<Int> {
        CodeLineRangeHelper.selectedLineIndices(for: textView.selectedRange(), in: textView.string as NSString)
    }

    func applyGutterAction(_ action: CodeGutterAction, lines: Set<Int>) {
        switch action {
        case .highlight: currentAnnotations.toggleHighlight(lines: lines)
        case .blur: currentAnnotations.toggleBlur(lines: lines)
        case .diffAdded: currentAnnotations.toggleDiff(.added, lines: lines)
        case .diffRemoved: currentAnnotations.toggleDiff(.removed, lines: lines)
        case .clear: currentAnnotations.clear(lines: lines)
        }
        syncAnnotationControls()
        syncGutter()
        updateDiffBannerVisibility()
        emitChange(isCodeEdit: false)
    }

    func emitChange(isCodeEdit: Bool) {
        onDocumentChanged?(textView.string, currentTitle, selectedLanguage, currentAnnotations, isCodeEdit)
    }

    @objc
    func handleTextStorageEdited(_ notification: Notification) {
        guard !isUpdatingProgrammatically, let storage = notification.object as? NSTextStorage,
              storage.editedMask.contains(.editedCharacters) else { return }
        syncCodeIfChanged()
    }

    @objc
    func handleUndoRedoNotification() {
        guard !isUpdatingProgrammatically else { return }
        syncCodeIfChanged()
        syncTitleIfChanged()
    }

    @objc
    func languageChanged() {
        guard let raw = languagePopup.selectedItem?.representedObject as? String,
              let lang = CodeLanguage(rawValue: raw) else { return }
        selectedLanguage = lang
        emitChange(isCodeEdit: false)
    }

    @objc
    func toggleHighlightClicked() { applyGutterAction(.highlight, lines: selectedLineIndices()) }
    @objc
    func toggleBlurClicked() { applyGutterAction(.blur, lines: selectedLineIndices()) }
    @objc
    func toggleDiffAddClicked() { applyGutterAction(.diffAdded, lines: selectedLineIndices()) }
    @objc
    func toggleDiffRemoveClicked() { applyGutterAction(.diffRemoved, lines: selectedLineIndices()) }

    @objc
    func clearLineMarksClicked() {
        let lines = selectedLineIndices()
        if lines.count == 1, !currentAnnotations.hasAnyMark(in: lines) {
            currentAnnotations.clearAll()
        } else {
            currentAnnotations.clear(lines: lines)
        }
        syncAnnotationControls()
        syncGutter()
        updateDiffBannerVisibility()
        emitChange(isCodeEdit: false)
    }

    @objc
    func dimUnfocusedToggled() {
        currentAnnotations.dimUnfocusedLines = dimCheckbox.state == .on
        emitChange(isCodeEdit: false)
    }

    @objc
    func applyDetectedDiffClicked() {
        let detected = CodeCardDiffDetector.detectDiffLines(in: textView.string)
        currentAnnotations.diffAddedLines = detected.added
        currentAnnotations.diffRemovedLines = detected.removed
        currentAnnotations.hideDiffMarkers = hideDiffCheckbox.state == .on
        syncAnnotationControls()
        syncGutter()
        updateDiffBannerVisibility()
        emitChange(isCodeEdit: false)
    }

    @objc
    func hideDiffMarkersToggled() {
        currentAnnotations.hideDiffMarkers = hideDiffCheckbox.state == .on
        emitChange(isCodeEdit: false)
    }

    @objc
    func dismissDiffBannerClicked() {
        dismissedDiffBanner = true
        diffBanner.isHidden = true
    }
}
