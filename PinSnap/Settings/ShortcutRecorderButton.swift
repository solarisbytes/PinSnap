import Carbon.HIToolbox
import Cocoa

@MainActor
final class ShortcutRecorderButton: NSButton {
    override var wantsUpdateLayer: Bool { false }

    var shortcut: HotKeyShortcut? {
        didSet {
            if !isRecording {
                title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
            }
        }
    }

    var actionTitle: String = ""
    var allowsClear = false
    var onValidationMessage: ((String) -> Void)?
    var onBeginRecording: ((ShortcutRecorderButton) -> Void)?
    var onEndRecording: (() -> Void)?
    var onShortcutChanged: (() -> Void)?
    var validateCandidate: ((HotKeyShortcut) -> String?)?

    private(set) var isRecording = false

    override var acceptsFirstResponder: Bool { true }

    override var title: String {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        let weight: NSFont.Weight = shortcut == nil && !isRecording ? .regular : .medium
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: weight)
        let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return NSSize(width: max(92, textWidth + 20), height: 26)
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        return result
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override var focusRingMaskBounds: NSRect { isRecording ? .zero : bounds }

    override func drawFocusRingMask() {
        guard !isRecording else { return }
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func draw(_: NSRect) {
        drawBackground()
        drawRecordingRingIfNeeded()
        drawKeycapTitle()
    }

    private func drawRecordingRingIfNeeded() {
        guard isRecording else { return }
        let ringPath = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
            xRadius: 6,
            yRadius: 6
        )
        let accentSoft = SettingsPalette.resolved(
            SettingsPalette.accentSoft,
            appearance: effectiveAppearance
        )
        accentSoft.setStroke()
        ringPath.lineWidth = 2.5
        ringPath.stroke()
    }

    private func drawBackground() {
        let rect = bounds.insetBy(dx: 0.25, dy: 0.25)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        let background = SettingsPalette.resolved(
            SettingsPalette.keycapBackground,
            appearance: effectiveAppearance
        )
        let isFocused = window?.firstResponder === self
        let border = SettingsPalette.resolved(
            isRecording || isFocused ? SettingsPalette.accent : SettingsPalette.keycapBorder,
            appearance: effectiveAppearance
        )
        let shadowColor = SettingsPalette.resolved(
            SettingsPalette.keycapShadow,
            appearance: effectiveAppearance
        )

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = shadowColor
        shadow.shadowBlurRadius = 0
        shadow.shadowOffset = NSSize(width: 0, height: 1)
        shadow.set()
        background.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        border.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    private func drawKeycapTitle() {
        let weight: NSFont.Weight = shortcut == nil && !isRecording ? .regular : .medium
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: weight)
        let color: NSColor = if isRecording {
            SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
        } else if shortcut == nil {
            SettingsPalette.resolved(SettingsPalette.tertiary, appearance: effectiveAppearance)
        } else {
            SettingsPalette.resolved(SettingsPalette.label, appearance: effectiveAppearance)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .kern: 0.24,
            .paragraphStyle: paragraph
        ]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let textRect = NSRect(
            x: 0,
            y: (bounds.height - textSize.height) / 2,
            width: bounds.width,
            height: textSize.height
        )
        (title as NSString).draw(in: textRect, withAttributes: attributes)
    }

    init(shortcut: HotKeyShortcut?) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .default
        font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        target = self
        action = #selector(beginRecording)
        heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    @objc
    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        state = .on
        title = L10n.tr("settings.shortcuts.recording")
        noteFocusRingMaskChanged()
        needsDisplay = true
        onBeginRecording?(self)
        window?.makeFirstResponder(self)
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        state = .off
        title = shortcut?.displayString ?? L10n.tr("settings.shortcuts.notSet")
        noteFocusRingMaskChanged()
        needsDisplay = true
        onEndRecording?()
    }

    func clearShortcut() {
        cancelRecording()
        shortcut = nil
        onValidationMessage?("")
        onShortcutChanged?()
    }

    override func resignFirstResponder() -> Bool {
        onValidationMessage?("")
        cancelRecording()
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        return handleRecordedKey(event)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        _ = handleRecordedKey(event)
    }

    private func handleRecordedKey(_ event: NSEvent) -> Bool {
        if Int(event.keyCode) == kVK_Escape {
            onValidationMessage?("")
            cancelRecording()
            return true
        }
        if Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete {
            if allowsClear {
                clearShortcut()
            } else {
                onValidationMessage?(L10n.tr("settings.shortcuts.required"))
                cancelRecording()
            }
            return true
        }
        let modifiers = HotKeyShortcut.carbonModifiers(from: event.modifierFlags)
        let candidate = HotKeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)
        guard candidate.isValid else {
            onValidationMessage?(L10n.tr("settings.shortcuts.modifierNote"))
            return true
        }
        if let conflict = validateCandidate?(candidate) {
            onValidationMessage?(conflict)
            cancelRecording()
            return true
        }
        shortcut = candidate
        onValidationMessage?("")
        cancelRecording()
        needsDisplay = true
        onShortcutChanged?()
        return true
    }
}
