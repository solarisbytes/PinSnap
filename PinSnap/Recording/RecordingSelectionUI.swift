import AppKit

struct RecordingSelectionScreen: Sendable {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let visibleFrame: CGRect
    let scale: CGFloat
    let snapCandidates: [CGRect]

    var pixelSize: CGSize {
        CGSize(width: frame.width * scale, height: frame.height * scale)
    }

    func pixelRect(for localSelectionRect: CGRect) -> CGRect {
        CoordinateConverter.pixelCropRect(
            forLocalAppKit: localSelectionRect,
            screenSize: frame.size,
            imagePixelSize: pixelSize
        )
    }

    func isValidSelection(_ localSelectionRect: CGRect) -> Bool {
        let pixelRect = pixelRect(for: localSelectionRect)
        return pixelRect.width >= 2 && pixelRect.height >= 2
    }
}

enum RecordingSelectionRequestBuilder {
    static func makeRequest(
        screen: RecordingSelectionScreen,
        localSelectionRect: CGRect,
        overlayWindowNumbers: [Int]
    ) -> RecordScreenRequest? {
        let screenBounds = CGRect(origin: .zero, size: screen.frame.size)
        let clipped = localSelectionRect.standardized.intersection(screenBounds)
        guard clipped.width > 0, clipped.height > 0, screen.isValidSelection(clipped) else { return nil }
        return RecordScreenRequest(
            displayID: screen.displayID,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            localSelectionRect: clipped,
            globalSelectionRect: CoordinateConverter.globalAppKitRect(
                fromLocal: clipped,
                screenFrame: screen.frame
            ),
            screenPixelSize: screen.pixelSize,
            overlayWindowNumbers: overlayWindowNumbers
        )
    }
}

@MainActor
final class RecordingSelectionToolbarView: NSView {
    var onStart: (() -> Void)?
    var onCancel: (() -> Void)?

    private let startButton = NSButton()
    private let cancelButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    private func setupUI() {
        HUDStyle.applySurface(to: self, cornerRadius: HUDStyle.Radius.medium)

        configureButton(
            startButton,
            title: L10n.tr("record.selection.start"),
            symbol: "record.circle.fill",
            background: .systemRed
        )
        startButton.target = self
        startButton.action = #selector(startClicked)

        configureButton(
            cancelButton,
            title: L10n.tr("record.selection.cancel"),
            symbol: "xmark",
            background: HUDStyle.hoverFill
        )
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)

        let stack = NSStackView(views: [cancelButton, startButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func configureButton(
        _ button: NSButton,
        title: String,
        symbol: String,
        background: NSColor
    ) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        button.contentTintColor = .white
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.wantsLayer = true
        button.layer?.cornerRadius = HUDStyle.Radius.small
        button.layer?.backgroundColor = background.cgColor
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 26),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 62)
        ])
    }

    @objc
    private func startClicked() { onStart?() }

    @objc
    private func cancelClicked() { onCancel?() }
}

enum RecordingSelectionCursor {
    static func cursor(
        at point: CGPoint,
        selection: CGRect?,
        toolbarFrame: CGRect?
    ) -> NSCursor {
        if let toolbarFrame, toolbarFrame.contains(point) {
            return .arrow
        }
        guard let selection else { return .crosshair }
        if let handle = SelectionGeometry.hitTestHandle(at: point, in: selection) {
            return resizeCursor(for: handle)
        }
        if selection.contains(point) {
            return .openHand
        }
        return .crosshair
    }

    static func resizeCursor(for handle: SelectionHandle) -> NSCursor {
        OverlayDrawing.resizeCursor(for: handle)
    }
}
