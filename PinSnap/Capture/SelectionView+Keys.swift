import AppKit
import Carbon.HIToolbox

extension SelectionView {
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if handleSessionShortcutKey(keyCode: Int(event.keyCode), flags: flags) {
            return
        }
        if handleSelectionArrowOrDeleteKey(keyCode: event.keyCode, flags: flags) {
            return
        }
        super.keyDown(with: event)
    }

    private func handleSessionShortcutKey(keyCode: Int, flags: NSEvent.ModifierFlags) -> Bool {
        if keyCode == kVK_Escape {
            handleEscapeKey()
            return true
        }
        if keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
            handleReturnKey()
            return true
        }
        guard activeTextField == nil, !isInlineBarActive else { return false }
        if flags == [.shift], keyCode == kVK_ANSI_C {
            cycleColorFormat()
            return true
        }
        guard flags.isEmpty else { return false }
        return handlePlainSessionKey(keyCode)
    }

    private func handlePlainSessionKey(_ keyCode: Int) -> Bool {
        switch keyCode {
        case kVK_ANSI_C: handleColorPickKey()
        case kVK_ANSI_U: toggleSizeUnit()
        case kVK_ANSI_0:
            guard isContentZoomed else { return true }
            resetContentZoom()
            showHint(L10n.format("selection.hint.contentZoom", 100), duration: 0.9)
        case kVK_ANSI_Comma: stepHistoryBackward()
        case kVK_ANSI_Period: stepHistoryForward()
        case kVK_ANSI_W, kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D:
            if selectionRect == nil {
                handleMagnifierWASDKey(keyCode)
            } else {
                showHint(L10n.tr("selection.hint.wasdNoSelection"), duration: 1.2)
            }
        default:
            return false
        }
        return true
    }

    private func handleMagnifierWASDKey(_ keyCode: Int) {
        switch keyCode {
        case kVK_ANSI_W: nudgeMagnifier(dx: 0, dy: -1)
        case kVK_ANSI_A: nudgeMagnifier(dx: -1, dy: 0)
        case kVK_ANSI_S: nudgeMagnifier(dx: 0, dy: 1)
        case kVK_ANSI_D: nudgeMagnifier(dx: 1, dy: 0)
        default: break
        }
    }

    private func handleSelectionArrowOrDeleteKey(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        let code = Int(keyCode)
        if code == kVK_Delete || code == kVK_ForwardDelete {
            guard activeTextField == nil, !isInlineBarActive, selectedAnnotationID != nil else { return false }
            deleteSelectedAnnotation()
            return true
        }
        let isArrow = code == kVK_LeftArrow || code == kVK_RightArrow
            || code == kVK_DownArrow || code == kVK_UpArrow
        guard isArrow, !isInlineBarActive, flags.isDisjoint(with: [.command, .control]) else {
            return false
        }
        if selectedAnnotationID != nil {
            nudgeSelectedAnnotation(keyCode: keyCode, isShiftPressed: flags.contains(.shift))
            return true
        }
        if flags.contains(.option) {
            adjustSelectionEdge(keyCode: keyCode, shrink: flags.contains(.shift))
        } else {
            moveSelectionWithArrow(keyCode: keyCode, isShiftPressed: flags.contains(.shift))
        }
        return true
    }
}

extension SelectionView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard activeTextField == nil, !isInlineBarActive else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "z" {
            performUndo()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            performRedo()
            return true
        }
        if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "s" {
            onSavePNG?()
            return true
        }
        if flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "s" {
            onQuickSave?()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "e" {
            beginExactSizeInput()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
