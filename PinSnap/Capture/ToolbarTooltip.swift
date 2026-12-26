import AppKit

/// Pure grouping definition for compact toolbar tool slots.
enum ToolbarToolGroup: CaseIterable, Hashable, Sendable {
    case shape
    case brush
    case privacy
    case extras

    var tools: [AnnotationTool] {
        switch self {
        case .shape: [.rectangle, .roundedRectangle, .ellipse, .line]
        case .brush: [.freehand, .highlighter]
        case .privacy: [.mosaic, .blur]
        case .extras: [.stepCounter, .magnifier]
        }
    }

    var defaultTool: AnnotationTool { tools[0] }
    var alwaysOpensMenuOnClick: Bool { self == .extras }

    func contains(_ tool: AnnotationTool) -> Bool {
        tools.contains(tool)
    }

    static func group(containing tool: AnnotationTool) -> ToolbarToolGroup? {
        allCases.first { $0.contains(tool) }
    }
}

/// Unified icon and label lookup for capture and pin annotation toolbar buttons/menus.
enum ToolbarIconLibrary {
    static var symbolConfig: NSImage.SymbolConfiguration {
        NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
    }

    private static let symbolNames: [AnnotationTool: String] = [
        .select: "cursorarrow",
        .rectangle: "rectangle",
        .roundedRectangle: "rectangle",
        .ellipse: "circle",
        .line: "line.diagonal",
        .arrow: "arrow.up.right",
        .freehand: "pencil",
        .highlighter: "highlighter",
        .text: "textformat",
        .stepCounter: "1.circle",
        .magnifier: "magnifyingglass.circle",
        .mosaic: "checkerboard.rectangle",
        .blur: "drop",
        .eraser: "eraser"
    ]

    static func symbolImage(_ name: String, accessibilityDescription: String? = nil) -> NSImage? {
        let base = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)
        let image = base?.withSymbolConfiguration(symbolConfig) ?? base
        image?.isTemplate = true
        return image
    }

    static func icon(for tool: AnnotationTool, accessibilityDescription: String? = nil) -> NSImage? {
        if tool == .roundedRectangle {
            return makeRoundedRectangleImage(accessibilityDescription: accessibilityDescription)
        }
        return symbolImage(symbolName(for: tool), accessibilityDescription: accessibilityDescription)
    }

    static func symbolName(for tool: AnnotationTool) -> String {
        symbolNames[tool] ?? "questionmark.square"
    }

    static func tooltip(for tool: AnnotationTool) -> String {
        tooltipLookups[tool]?() ?? L10n.tr("toolbar.tool.select")
    }

    static func menuTitle(for tool: AnnotationTool) -> String {
        menuTitleLookups[tool]?() ?? tooltip(for: tool)
    }

    private static let tooltipLookups: [AnnotationTool: @Sendable () -> String] = [
        .select: { L10n.tr("toolbar.tool.select") },
        .rectangle: { L10n.tr("toolbar.tool.rectangle") },
        .roundedRectangle: { L10n.tr("toolbar.tool.roundedRectangle") },
        .ellipse: { L10n.tr("toolbar.tool.ellipse") },
        .line: { L10n.tr("toolbar.tool.line") },
        .arrow: { L10n.tr("toolbar.tool.arrow") },
        .freehand: { L10n.tr("toolbar.tool.freehand") },
        .highlighter: { L10n.tr("toolbar.tool.highlighter") },
        .text: { L10n.tr("toolbar.tool.text") },
        .stepCounter: { L10n.tr("toolbar.tool.stepCounter") },
        .magnifier: { L10n.tr("toolbar.tool.magnifier") },
        .mosaic: { L10n.tr("toolbar.tool.mosaic") },
        .blur: { L10n.tr("toolbar.tool.blur") },
        .eraser: { L10n.tr("toolbar.tool.eraser") }
    ]

    private static let menuTitleLookups: [AnnotationTool: @Sendable () -> String] = [
        .rectangle: { L10n.tr("toolbar.menu.tool.rectangle") },
        .roundedRectangle: { L10n.tr("toolbar.menu.tool.roundedRectangle") },
        .ellipse: { L10n.tr("toolbar.menu.tool.ellipse") },
        .line: { L10n.tr("toolbar.menu.tool.line") },
        .freehand: { L10n.tr("toolbar.menu.tool.freehand") },
        .highlighter: { L10n.tr("toolbar.menu.tool.highlighter") },
        .stepCounter: { L10n.tr("toolbar.menu.tool.stepCounter") },
        .magnifier: { L10n.tr("toolbar.menu.tool.magnifier") },
        .mosaic: { L10n.tr("toolbar.menu.tool.mosaic") },
        .blur: { L10n.tr("toolbar.menu.tool.blur") }
    ]

    static func groupTooltip(for group: ToolbarToolGroup, activeTool: AnnotationTool) -> String {
        if group.alwaysOpensMenuOnClick, !group.contains(activeTool) {
            return L10n.tr("toolbar.group.extras")
        }
        return "\(tooltip(for: activeTool)) · \(L10n.tr("toolbar.group.hint"))"
    }

    /// Four-sided symmetric rounded rectangle template image (SF Symbols only provides top-rounded rectangles).
    private static func makeRoundedRectangleImage(accessibilityDescription: String?) -> NSImage {
        let size = CGSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 1.7, dy: 2.9)
            let path = NSBezierPath(roundedRect: inset, xRadius: 3.1, yRadius: 3.1)
            path.lineWidth = 1.35
            NSColor.labelColor.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}

/// Pure timing and frame placement rules for delayed HUD tooltips.
enum ToolbarTooltipPolicy {
    static let initialDelay: TimeInterval = 0.40
    static let warmSwitchDelay: TimeInterval = 0.10
    static let warmWindow: TimeInterval = 0.60

    static func delay(sinceLastHidden elapsed: TimeInterval?) -> TimeInterval {
        guard let elapsed, elapsed >= 0, elapsed <= warmWindow else {
            return initialDelay
        }
        return warmSwitchDelay
    }

    static func preferredFrame(
        tooltipSize: CGSize,
        anchorRect: CGRect,
        in visibleFrame: CGRect,
        gap: CGFloat = 6,
        margin: CGFloat = 6
    ) -> CGRect {
        let maxWidth = max(1, visibleFrame.width - margin * 2)
        let maxHeight = max(1, visibleFrame.height - margin * 2)
        let clampedSize = CGSize(width: min(tooltipSize.width, maxWidth), height: min(tooltipSize.height, maxHeight))
        var originY = anchorRect.maxY + gap
        if originY + clampedSize.height > visibleFrame.maxY - margin {
            originY = anchorRect.minY - gap - clampedSize.height
        }
        originY = min(
            max(originY, visibleFrame.minY + margin),
            max(visibleFrame.minY + margin, visibleFrame.maxY - clampedSize.height - margin)
        )
        let idealX = anchorRect.midX - clampedSize.width / 2
        let maxX = max(visibleFrame.minX + margin, visibleFrame.maxX - clampedSize.width - margin)
        let originX = min(max(idealX, visibleFrame.minX + margin), maxX)
        return CGRect(origin: CGPoint(x: originX, y: originY), size: clampedSize)
    }
}

/// Shared non-activating dark HUD tooltip bubble with delayed reveal and warm quick-switch.
@MainActor
final class ToolbarTooltipController {
    private(set) var panel: NSPanel?
    private let label = NSTextField(labelWithString: "")
    private var pendingShowWorkItem: DispatchWorkItem?
    private weak var currentAnchor: NSView?
    private var lastHiddenAt: Date?

    var hasPendingShow: Bool { pendingShowWorkItem != nil }
    var isVisible: Bool { panel?.isVisible == true }

    func scheduleShow(text: String, for anchor: NSView) {
        cancelPending()
        guard !text.isEmpty, anchor.window != nil, !anchor.isHiddenOrHasHiddenAncestor else {
            hide()
            return
        }
        currentAnchor = anchor
        let elapsed = lastHiddenAt.map { Date().timeIntervalSince($0) }
        let delay = ToolbarTooltipPolicy.delay(sinceLastHidden: elapsed)

        let item = DispatchWorkItem { [weak self, weak anchor] in
            guard let self, let anchor, currentAnchor === anchor else { return }
            present(text: text, for: anchor)
        }
        pendingShowWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func hide(for anchor: NSView? = nil) {
        if let anchor, let currentAnchor, currentAnchor !== anchor {
            return
        }
        cancelPending()
        currentAnchor = nil
        guard let panel, panel.isVisible else { return }
        lastHiddenAt = Date()
        panel.orderOut(nil)
    }

    func cleanup() {
        cancelPending()
        currentAnchor = nil
        lastHiddenAt = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func cancelPending() {
        pendingShowWorkItem?.cancel()
        pendingShowWorkItem = nil
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let content = NSView()
        content.wantsLayer = true
        content.layer?.cornerRadius = 6
        content.layer?.backgroundColor = NSColor(white: 0.10, alpha: 0.96).cgColor
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor

        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = NSColor(white: 0.96, alpha: 1)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -9),
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 4.5),
            label.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4.5)
        ])

        let tooltipPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 24),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        tooltipPanel.isOpaque = false
        tooltipPanel.backgroundColor = .clear
        tooltipPanel.hasShadow = true
        tooltipPanel.ignoresMouseEvents = true
        tooltipPanel.isReleasedWhenClosed = false
        tooltipPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        tooltipPanel.contentView = content
        panel = tooltipPanel
        return tooltipPanel
    }

    func present(text: String, for anchor: NSView) {
        guard let hostWindow = anchor.window, hostWindow.isVisible, !anchor.isHiddenOrHasHiddenAncestor else {
            return
        }
        currentAnchor = anchor
        let tooltipPanel = ensurePanel()
        label.stringValue = text
        tooltipPanel.contentView?.layoutSubtreeIfNeeded()
        let size = tooltipPanel.contentView?.fittingSize ?? CGSize(width: 100, height: 24)
        let anchorInWindow = anchor.convert(anchor.bounds, to: nil)
        let anchorOnScreen = hostWindow.convertToScreen(anchorInWindow)
        let visibleFrame = hostWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = ToolbarTooltipPolicy.preferredFrame(
            tooltipSize: size,
            anchorRect: anchorOnScreen,
            in: visibleFrame
        )
        tooltipPanel.level = NSWindow.Level(rawValue: hostWindow.level.rawValue + 1)
        tooltipPanel.setFrame(frame, display: true)
        tooltipPanel.alphaValue = 0
        tooltipPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            tooltipPanel.animator().alphaValue = 1
        }
    }
}
