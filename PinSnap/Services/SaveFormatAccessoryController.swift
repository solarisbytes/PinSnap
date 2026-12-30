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

        let label = UIComponentFactory.label(
            L10n.tr("save.format.label"),
            fontSize: 12,
            weight: .regular
        )
        UIComponentFactory.configurePopup(
            popUpButton,
            options: formats.map { ($0.displayTitle, $0.rawValue) },
            target: self,
            action: #selector(formatChanged),
            controlSize: nil
        )
        UIComponentFactory.selectPopupItem(
            popUpButton,
            rawValue: selectedFormat.rawValue,
            fallbackFirst: true
        )

        let row = UIComponentFactory.row([label, popUpButton], spacing: 8)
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
        let raw = popUpButton.selectedItem?.representedObject as? String
        guard let raw,
              let format = ImageExportFormat(rawValue: raw),
              formats.contains(format)
        else { return }
        selectedFormat = format
        guard let panel else { return }
        panel.allowedContentTypes = [selectedFormat.utType]
        let currentName = panel.nameFieldStringValue
        let baseName = (currentName as NSString).deletingPathExtension
        let safeBase = baseName.isEmpty ? "PinSnap" : baseName
        panel.nameFieldStringValue = "\(safeBase).\(selectedFormat.fileExtension)"
    }
}
