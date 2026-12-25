import AppKit

@MainActor
final class CodeCardPreviewView: NSView {
    private let imageCanvas = CodeCardImageCanvasView()
    private let metaLabel = NSTextField(labelWithString: "")

    var onDropFileURLs: (([URL]) -> Void)? {
        didSet { imageCanvas.onDropFileURLs = onDropFileURLs }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func update(result: CodeCardRenderResult, isTransparent: Bool) {
        imageCanvas.renderedImage = result.image
        imageCanvas.isTransparentBackground = isTransparent
        let scaleText = formatScale(result.metrics.effectiveExportScale)
        var meta = "\(result.image.width) × \(result.image.height) px · \(scaleText)"
        if result.metrics.wasLineCountTruncated {
            let notice = L10n.format(
                "codeCard.preview.truncated",
                fallback: " · 仅渲染前 %d / %d 行",
                result.metrics.renderedSourceLineCount,
                result.metrics.totalSourceLines
            )
            meta += notice
        }
        metaLabel.stringValue = meta
    }

    func clear() {
        imageCanvas.renderedImage = nil
        metaLabel.stringValue = ""
    }

    private func buildUI() {
        imageCanvas.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.alignment = .center
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(imageCanvas)
        addSubview(metaLabel)
        NSLayoutConstraint.activate([
            imageCanvas.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            imageCanvas.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            imageCanvas.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            imageCanvas.bottomAnchor.constraint(equalTo: metaLabel.topAnchor, constant: -4),
            metaLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            metaLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            metaLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            metaLabel.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    private func formatScale(_ scale: CGFloat) -> String {
        if abs(scale - scale.rounded()) < 0.01 {
            return "\(Int(scale.rounded()))x"
        }
        return String(format: "%.2fx", scale)
    }
}

@MainActor
private final class CodeCardImageCanvasView: NSView {
    var renderedImage: CGImage? {
        didSet { needsDisplay = true }
    }

    var isTransparentBackground = false {
        didSet { needsDisplay = true }
    }

    var onDropFileURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.windowBackgroundColor.blended(withFraction: 0.06, of: .labelColor)?.setFill()
        bounds.fill()

        guard let renderedImage, renderedImage.width > 0, renderedImage.height > 0 else { return }
        let drawRect = aspectFitRect(
            imageSize: CGSize(width: renderedImage.width, height: renderedImage.height),
            in: bounds.insetBy(dx: 14, dy: 14)
        )
        guard drawRect.width > 1, drawRect.height > 1 else { return }

        if isTransparentBackground {
            drawCheckerboard(in: drawRect)
        }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.draw(renderedImage, in: drawRect)
        context.restoreGState()
    }

    private func aspectFitRect(imageSize: CGSize, in container: CGRect) -> CGRect {
        guard container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let targetWidth = imageSize.width * scale
        let targetHeight = imageSize.height * scale
        return CGRect(
            x: container.midX - targetWidth * 0.5,
            y: container.midY - targetHeight * 0.5,
            width: targetWidth,
            height: targetHeight
        )
    }

    private func drawCheckerboard(in rect: CGRect) {
        let cell: CGFloat = 10
        let light = NSColor(white: 0.94, alpha: 1.0)
        let dark = NSColor(white: 0.80, alpha: 1.0)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: rect)
        let cols = Int(ceil(rect.width / cell))
        let rows = Int(ceil(rect.height / cell))
        for row in 0 ..< rows {
            for col in 0 ..< cols {
                let color = (row + col).isMultiple(of: 2) ? light : dark
                context.setFillColor(color.cgColor)
                context.fill(CGRect(
                    x: rect.minX + CGFloat(col) * cell,
                    y: rect.minY + CGFloat(row) * cell,
                    width: cell,
                    height: cell
                ))
            }
        }
        context.restoreGState()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = droppedFileURLs(from: sender)
        return urls.isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropFileURLs?(urls)
        return true
    }

    private func droppedFileURLs(from sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }
}
