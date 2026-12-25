import AppKit
import Carbon.HIToolbox

@MainActor
final class CodeCardWindow: NSWindow {
    var onCopyShortcut: (() -> Void)?
    var onSaveShortcut: (() -> Void)?
    var onQuickSaveShortcut: (() -> Void)?
    var onPinShortcut: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else {
            return super.performKeyEquivalent(with: event)
        }
        let hasMarkedText = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
        let hasShift = flags.contains(.shift)
        if hasMarkedText {
            if isReturnKey(event.keyCode) { return false }
            return super.performKeyEquivalent(with: event)
        }
        if handleWindowOrFindShortcut(event, hasShift: hasShift) { return true }
        if handleExportShortcut(event, hasShift: hasShift) { return true }
        if handleStandardEditShortcut(event, hasShift: hasShift) { return true }
        return super.performKeyEquivalent(with: event)
    }

    private func isReturnKey(_ keyCode: UInt16) -> Bool {
        Int(keyCode) == kVK_Return || Int(keyCode) == kVK_ANSI_KeypadEnter
    }

    private func handleWindowOrFindShortcut(_ event: NSEvent, hasShift: Bool) -> Bool {
        guard !hasShift, let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch chars {
        case "w":
            performClose(nil)
            return true
        case "f":
            let findItem = NSMenuItem()
            findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
            return NSApp.sendAction(#selector(NSTextView.performFindPanelAction(_:)), to: nil, from: findItem)
        default:
            return false
        }
    }

    private func handleExportShortcut(_ event: NSEvent, hasShift: Bool) -> Bool {
        if isReturnKey(event.keyCode), !hasShift {
            onCopyShortcut?()
            return true
        }
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch (chars, hasShift) {
        case ("s", false):
            onSaveShortcut?()
            return true
        case ("s", true):
            onQuickSaveShortcut?()
            return true
        case ("p", true):
            onPinShortcut?()
            return true
        default:
            return false
        }
    }

    private func handleStandardEditShortcut(_ event: NSEvent, hasShift: Bool) -> Bool {
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch (chars, hasShift) {
        case ("c", false):
            return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case ("v", false):
            return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        case ("x", false):
            return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case ("a", false):
            return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case ("z", false):
            return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
        case ("z", true):
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
        default:
            return false
        }
    }
}
