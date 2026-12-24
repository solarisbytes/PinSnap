import Carbon.HIToolbox
import Cocoa

@MainActor
final class ShortcutSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let capturePopup = NSPopUpButton()
    private let pinPopup = NSPopUpButton()
    private var onApply: ((HotKeyShortcut, HotKeyShortcut) -> Bool)?
    var onClose: (() -> Void)?

    init(
        capture: HotKeyShortcut,
        pin: HotKeyShortcut,
        onApply: @escaping (HotKeyShortcut, HotKeyShortcut) -> Bool
    ) {
        self.onApply = onApply
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "快捷键设置"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        buildContent(capture: capture, pin: pin)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showWindowAndActivate() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func reload(capture: HotKeyShortcut, pin: HotKeyShortcut) {
        selectShortcut(capture, in: capturePopup)
        selectShortcut(pin, in: pinPopup)
    }

    func windowWillClose(_: Notification) {
        onClose?()
    }

    private func buildContent(capture: HotKeyShortcut, pin: HotKeyShortcut) {
        guard let contentView = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        configurePopup(capturePopup, current: capture)
        configurePopup(pinPopup, current: pin)

        stack.addArrangedSubview(makeRow(title: "截图快捷键：", popup: capturePopup))
        stack.addArrangedSubview(makeRow(title: "贴图快捷键：", popup: pinPopup))

        let note = NSTextField(wrappingLabelWithString: "提示：部分 Mac 键盘需配合 Fn 使用功能键。若与其他应用冲突，修改后将立即重新注册。")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)

        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveClicked(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        stack.addArrangedSubview(saveButton)

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20)
        ])
    }

    private func makeRow(title: String, popup: NSPopUpButton) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        let row = NSStackView(views: [label, popup])
        row.orientation = .horizontal
        row.spacing = 12
        return row
    }

    private func configurePopup(_ popup: NSPopUpButton, current: HotKeyShortcut) {
        let options: [(String, UInt32)] = [
            ("F1", UInt32(kVK_F1)), ("F2", UInt32(kVK_F2)), ("F3", UInt32(kVK_F3)),
            ("F4", UInt32(kVK_F4)), ("F5", UInt32(kVK_F5)), ("F6", UInt32(kVK_F6)),
            ("F7", UInt32(kVK_F7)), ("F8", UInt32(kVK_F8)), ("F9", UInt32(kVK_F9)),
            ("F10", UInt32(kVK_F10)), ("F11", UInt32(kVK_F11)), ("F12", UInt32(kVK_F12))
        ]
        for (title, keyCode) in options {
            popup.addItem(withTitle: title)
            popup.lastItem?.tag = Int(keyCode)
        }
        selectShortcut(current, in: popup)
    }

    private func selectShortcut(_ shortcut: HotKeyShortcut, in popup: NSPopUpButton) {
        if popup.indexOfItem(withTag: Int(shortcut.keyCode)) == -1 {
            popup.addItem(withTitle: shortcut.displayString)
            popup.lastItem?.tag = Int(shortcut.keyCode)
        }
        popup.selectItem(withTag: Int(shortcut.keyCode))
    }

    @objc
    private func saveClicked(_: NSButton) {
        guard let onApply else { return }
        let capture = HotKeyShortcut(keyCode: UInt32(capturePopup.selectedTag()), carbonModifiers: 0)
        let pin = HotKeyShortcut(keyCode: UInt32(pinPopup.selectedTag()), carbonModifiers: 0)
        guard ShortcutStore.areDistinct(capture, pin) else {
            let alert = NSAlert()
            alert.messageText = "快捷键重复"
            alert.informativeText = "截图与贴图快捷键不能相同，请选择不同的按键。"
            alert.runModal()
            return
        }
        if onApply(capture, pin) {
            close()
        }
    }
}
