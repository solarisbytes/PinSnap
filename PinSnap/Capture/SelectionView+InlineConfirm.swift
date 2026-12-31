import AppKit

/// Non-modal confirmation bar inside a capture session: exists directly as a SelectionView subview without running a
/// modal loop or changing window levels.
@MainActor
final class InlineConfirmBar: NSView {
    weak var ownerView: SelectionView?
    var userOnConfirm: (() -> Void)?
    var userOnCancel: (() -> Void)?

    init(message: String, confirmTitle: String, cancelTitle: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 384, height: 68))
        HUDStyle.applySurface(to: self, cornerRadius: HUDStyle.Radius.medium, fill: HUDStyle.surfaceStrong)

        let label = UIComponentFactory.label(message, fontSize: 12, weight: .medium, color: .white)
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 12, y: 38, width: 360, height: 20)
        addSubview(label)

        let cancel = NSButton(title: cancelTitle, target: self, action: #selector(cancelClicked))
        UIComponentFactory.styleRoundedButton(cancel, font: .systemFont(ofSize: 12))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 196, y: 7, width: 76, height: 25)
        addSubview(cancel)

        let confirm = NSButton(title: confirmTitle, target: self, action: #selector(confirmClicked))
        UIComponentFactory.styleRoundedButton(confirm, font: .systemFont(ofSize: 12, weight: .medium))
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
        presentInlineBar(
            bar,
            near: selectionRect ?? CGRect(origin: .zero, size: bounds.size),
            initialResponder: bar
        )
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

    /// Unified tiered Esc exit: inline confirmation/size input takes priority over text editing, and the capture
    /// session exits last.
    func handleEscapeKey() {
        if isShowingInlineConfirmation { return cancelInlineConfirmation() }
        if isEditingExactSize { return cancelExactSizeInput() }
        if activeTextField != nil { return cancelActiveText() }
        if selectedAnnotationID != nil {
            selectedAnnotationID = nil
            hoveredAnnotationID = nil
            layoutToolbar()
            needsDisplay = true
            notifySceneSync()
            return
        }
        if toolbarView.dismissSubToolbarIfNeeded() { return }
        onCancel?()
    }

    /// Unified tiered Return commit: inline confirmation/size input takes priority over text commit, and copy
    /// confirmation comes last.
    func handleReturnKey() {
        if isShowingInlineConfirmation { return confirmInlineConfirmation() }
        if isEditingExactSize {
            _ = commitExactSizeInput()
            return
        }
        if activeTextField != nil { return commitActiveTextIfNeeded() }
        onConfirmCopy?()
    }

    func presentInlineBar(_ view: NSView, near selection: CGRect, initialResponder: NSView) {
        toolbarView.dismissTransientUI()
        toolbarView.isHidden = true
        magnifierView.isHidden = true
        placeInlineBarNearSelection(view, near: selection)
        view.window?.makeKeyAndOrderFront(nil)
        view.window?.makeFirstResponder(initialResponder)
        needsDisplay = true
    }

    /// Shared positioning near the selection for inline input/confirmation bars: prefer above, fall back below when out
    /// of bounds, and clamp the whole bar within the visible area.
    func placeInlineBarNearSelection(_ bar: NSView, near selection: CGRect) {
        let host = overlayHost(forPrimaryLocalPoint: CGPoint(x: selection.midX, y: selection.maxY))
        if bar.superview !== host.view {
            bar.removeFromSuperview()
            host.view.addSubview(bar)
        }
        let localSelection = selection.offsetBy(dx: -host.originInPrimaryLocal.x, dy: -host.originInPrimaryLocal.y)
        let frame = FloatingPlacement.frameBelowOrAbove(
            size: bar.frame.size,
            anchor: localSelection,
            in: host.bounds,
            gap: 8,
            margin: 4,
            alignment: .center,
            preferBelow: false,
            clampsSize: false
        )
        bar.frame.origin = frame.origin
    }
}
