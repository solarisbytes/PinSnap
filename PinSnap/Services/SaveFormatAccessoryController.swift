import AppKit

struct SaveTarget {
    let url: URL
    let scopedDirectory: URL?
    let format: ImageExportFormat
}

@MainActor
final class SaveFormatAccessoryController: NSObject {
    let containerView: NSView
    let popUpButton = NSPopUpButton(frame: .zero, pullsDown: false)
    let formats: [ImageExportFormat]
    private weak var panel: NSSavePanel?
    private(set) var selectedFormat: ImageExportFormat

    init(panel: NSSavePanel, initialFormat: ImageExportFormat) {
        self.panel = panel
        let available = ImageExportFormat.supportedFormats
        formats = available.isEmpty ? [.png] : available
        selectedFormat = formats.contains(initialFormat) ? initialFormat : formats[0]
        containerView = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 36))
        super.init()

        let label = NSTextField(labelWithString: L10n.tr("save.format.label"))
        label.font = .systemFont(ofSize: 12)
        for format in formats {
            popUpButton.addItem(withTitle: format.displayTitle)
        }
        if let idx = formats.firstIndex(of: selectedFormat) {
            popUpButton.selectItem(at: idx)
        }
        popUpButton.target = self
        popUpButton.action = #selector(formatChanged)

        let row = NSStackView(views: [label, popUpButton])
        row.orientation = .horizontal
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(lessThanOrEqualTo: containerView.trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: containerView.centerYAnchor)
        ])
    }

    @objc
    private func formatChanged() {
        let index = popUpButton.indexOfSelectedItem
        guard index >= 0, index < formats.count else { return }
        selectedFormat = formats[index]
        guard let panel else { return }
        panel.allowedContentTypes = [selectedFormat.utType]
        let currentName = panel.nameFieldStringValue
        let baseName = (currentName as NSString).deletingPathExtension
        let safeBase = baseName.isEmpty ? "PinSnap" : baseName
        panel.nameFieldStringValue = "\(safeBase).\(selectedFormat.fileExtension)"
    }
}
