import AppKit

extension StatusBarController {
    func makeRecordingExportMenuItem() -> NSMenuItem {
        let submenu = UIComponentFactory.autoMenu()
        for (item, selector) in [
            (recordScreenItem, #selector(recordScreenClicked)),
            (recordCursorItem, #selector(recordCursorClicked))
        ] as [(NSMenuItem, Selector)] {
            item.action = selector
            item.target = self
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        for (item, selector) in [
            (exportLastRecordingGIFItem, #selector(exportLastRecordingGIFClicked)),
            (chooseVideoForGIFItem, #selector(chooseVideoForGIFClicked))
        ] as [(NSMenuItem, Selector)] {
            item.action = selector
            item.target = self
            submenu.addItem(item)
        }
        recordingExportMenuItem.submenu = submenu
        return recordingExportMenuItem
    }

    func refreshRecordingExportMenuItems(state: StatusMenuState) {
        recordingExportMenuItem.title = L10n.tr("menu.recordingExport")
        recordScreenItem.title = menuTitle(
            base: L10n.tr("menu.recordScreen"),
            action: .recordScreen,
            state: state
        )
        recordScreenItem.isEnabled = true
        recordCursorItem.title = L10n.tr("menu.recordCursor")
        recordCursorItem.state = state.recordingShowsCursor ? .on : .off
        recordCursorItem.isEnabled = !state.isRecordingActive
        exportLastRecordingGIFItem.title = L10n.tr("menu.exportLastRecordingGIF")
        chooseVideoForGIFItem.title = L10n.tr("menu.chooseVideoForGIF")
        exportLastRecordingGIFItem.isEnabled = state.canExportLastRecordingGIF
            && !state.isGIFExporting && !state.isRecordingActive
        chooseVideoForGIFItem.isEnabled = !state.isGIFExporting && !state.isRecordingActive
    }

    @objc
    private func recordScreenClicked() { onRecordScreen?() }

    @objc
    private func recordCursorClicked() { onToggleRecordCursor?() }

    @objc
    private func exportLastRecordingGIFClicked() { onExportLastRecordingGIF?() }

    @objc
    private func chooseVideoForGIFClicked() { onChooseVideoForGIF?() }
}
