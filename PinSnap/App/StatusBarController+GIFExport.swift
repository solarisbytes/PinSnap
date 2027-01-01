import AppKit

extension StatusBarController {
    func makeGIFExportMenuItem() -> NSMenuItem {
        let submenu = NSMenu()
        for (item, selector) in [
            (exportLastRecordingGIFItem, #selector(exportLastRecordingGIFClicked)),
            (chooseVideoForGIFItem, #selector(chooseVideoForGIFClicked))
        ] as [(NSMenuItem, Selector)] {
            item.action = selector
            item.target = self
            submenu.addItem(item)
        }
        exportGIFItem.submenu = submenu
        return exportGIFItem
    }

    func refreshGIFExportMenuItems(state: StatusMenuState) {
        exportGIFItem.title = L10n.tr("menu.exportGIF")
        exportLastRecordingGIFItem.title = L10n.tr("menu.exportLastRecordingGIF")
        chooseVideoForGIFItem.title = L10n.tr("menu.chooseVideoForGIF")
        exportLastRecordingGIFItem.isEnabled = state.canExportLastRecordingGIF
            && !state.isGIFExporting && !state.isRecordingActive
        chooseVideoForGIFItem.isEnabled = !state.isGIFExporting && !state.isRecordingActive
        exportGIFItem.isEnabled = exportLastRecordingGIFItem.isEnabled || chooseVideoForGIFItem.isEnabled
    }

    @objc
    private func exportLastRecordingGIFClicked() { onExportLastRecordingGIF?() }

    @objc
    private func chooseVideoForGIFClicked() { onChooseVideoForGIF?() }
}
