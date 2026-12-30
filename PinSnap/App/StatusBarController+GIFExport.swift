import AppKit

extension StatusBarController {
    func menuTitle(base: String, action: HotKeyAction, state: StatusMenuState) -> String {
        guard let shortcut = state.shortcuts[action] else { return base }
        return "\(base) (\(shortcut.displayString))"
    }

    func refreshPinMenuItems(state: StatusMenuState) {
        let visibilityBase = state.arePinsHidden
            ? L10n.tr("menu.pins.showAll")
            : L10n.tr("menu.pins.hideAll")
        togglePinsVisibilityItem.title = menuTitle(base: visibilityBase, action: .togglePinsVisibility, state: state)
        togglePinsVisibilityItem.isEnabled = state.pinCount > 0
        let reopenBase = L10n.tr("menu.pins.reopen")
        reopenClosedPinItem.title = menuTitle(base: reopenBase, action: .reopenLastClosedPin, state: state)
        reopenClosedPinItem.isEnabled = state.canReopenClosedPin
        closeAllPinsItem.title = state.pinCount > 0
            ? L10n.format("menu.pins.closeAll.count", state.pinCount)
            : L10n.tr("menu.pins.closeAll")
        closeAllPinsItem.isEnabled = state.pinCount > 0
        let restoreBase = state.mouseTransparentCount > 0
            ? L10n.format("menu.pins.restoreMouse.count", state.mouseTransparentCount)
            : L10n.tr("menu.pins.restoreMouse")
        restoreMouseItem.title = menuTitle(base: restoreBase, action: .restoreAllMouseEvents, state: state)
    }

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
