import AppKit

/// 截图会话内的非模态确认条：直接作为 SelectionView 子视图存在，不运行模态循环、不改窗口层级。
@MainActor
final class InlineConfirmBar: NSView {
    weak var ownerView: SelectionView?
    var userOnConfirm: (() -> Void)?
    var userOnCancel: (() -> Void)?

    init(message: String, confirmTitle: String, cancelTitle: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 384, height: 68))
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.96).cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor

        let label = NSTextField(labelWithString: message)
        label.textColor = .white
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 12, y: 38, width: 360, height: 20)
        addSubview(label)

        let cancel = NSButton(title: cancelTitle, target: self, action: #selector(cancelClicked))
        cancel.bezelStyle = .rounded
        cancel.font = .systemFont(ofSize: 12)
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 196, y: 7, width: 76, height: 25)
        addSubview(cancel)

        let confirm = NSButton(title: confirmTitle, target: self, action: #selector(confirmClicked))
        confirm.bezelStyle = .rounded
        confirm.font = .systemFont(ofSize: 12, weight: .medium)
        confirm.keyEquivalent = "\r"
        confirm.frame = NSRect(x: 280, y: 7, width: 92, height: 25)
        addSubview(confirm)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    @objc
    private func confirmClicked() {
        ownerView?.confirmInlineConfirmation()
    }

    @objc
    private func cancelClicked() {
        ownerView?.cancelInlineConfirmation()
    }
}

extension SelectionView {
    var isShowingInlineConfirmation: Bool { inlineConfirmBar != nil }

    var isInlineBarActive: Bool { isEditingExactSize || isShowingInlineConfirmation }

    func showInlineConfirmation(
        message: String,
        confirmTitle: String,
        cancelTitle: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        removeInlineConfirmation()
        if isEditingExactSize { _ = commitExactSizeInput() }
        commitActiveTextIfNeeded()

        let bar = InlineConfirmBar(message: message, confirmTitle: confirmTitle, cancelTitle: cancelTitle)
        bar.ownerView = self
        bar.userOnConfirm = onConfirm
        bar.userOnCancel = onCancel
        addSubview(bar)
        inlineConfirmBar = bar
        toolbarView.isHidden = true
        magnifierView.isHidden = true
        placeInlineBarNearSelection(bar, near: selectionRect ?? CGRect(origin: .zero, size: bounds.size))
        bar.window?.makeKeyAndOrderFront(nil)
        bar.window?.makeFirstResponder(bar)
        needsDisplay = true
    }

    func confirmInlineConfirmation() {
        resolveInlineConfirmation(confirmed: true)
    }

    func cancelInlineConfirmation() {
        resolveInlineConfirmation(confirmed: false)
    }

    private func resolveInlineConfirmation(confirmed: Bool) {
        guard let bar = inlineConfirmBar else { return }
        let action = confirmed ? bar.userOnConfirm : bar.userOnCancel
        removeInlineConfirmation()
        action?()
    }

    func removeInlineConfirmation() {
        guard inlineConfirmBar != nil else { return }
        inlineConfirmBar?.ownerView = nil
        inlineConfirmBar?.userOnConfirm = nil
        inlineConfirmBar?.userOnCancel = nil
        inlineConfirmBar?.removeFromSuperview()
        inlineConfirmBar = nil
        layoutToolbar()
        needsDisplay = true
    }

    /// 统一的 Esc 分级退出：内联确认/尺寸输入优先于文字编辑，最后才退出截图会话。
    func handleEscapeKey() {
        if isShowingInlineConfirmation { return cancelInlineConfirmation() }
        if isEditingExactSize { return cancelExactSizeInput() }
        if activeTextField != nil { return cancelActiveText() }
        onCancel?()
    }

    /// 统一的 Return 提交分级：内联确认/尺寸输入优先于文字提交，最后才确认复制。
    func handleReturnKey() {
        if isShowingInlineConfirmation { return confirmInlineConfirmation() }
        if isEditingExactSize {
            _ = commitExactSizeInput()
            return
        }
        if activeTextField != nil { return commitActiveTextIfNeeded() }
        onConfirmCopy?()
    }

    /// 内联输入/确认条共享的选区附近定位：优先放上方，越界时放下方并整体钳制在可视范围内。
    func placeInlineBarNearSelection(_ bar: NSView, near selection: CGRect) {
        let host = overlayHost(forPrimaryLocalPoint: CGPoint(x: selection.midX, y: selection.maxY))
        if bar.superview !== host.view {
            bar.removeFromSuperview()
            host.view.addSubview(bar)
        }
        let localSelection = selection.offsetBy(dx: -host.originInPrimaryLocal.x, dy: -host.originInPrimaryLocal.y)
        let hostBounds = host.bounds
        let size = bar.frame.size
        var originY = localSelection.maxY + 8
        if originY + size.height > hostBounds.maxY - 4 {
            originY = localSelection.minY - size.height - 8
        }
        originY = min(max(originY, hostBounds.minY + 4), max(hostBounds.minY + 4, hostBounds.maxY - size.height - 4))
        let originX = min(
            max(localSelection.midX - size.width / 2, hostBounds.minX + 4),
            max(hostBounds.minX + 4, hostBounds.maxX - size.width - 4)
        )
        bar.frame.origin = CGPoint(x: originX, y: originY)
    }
}
