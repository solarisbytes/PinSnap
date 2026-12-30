import AppKit

extension AppDelegate {
    func setupGIFExportCallbacks() {
        gifExportCoordinator.isRecordingActiveProvider = { [weak self] in
            self?.recordingCoordinator.isSessionActive ?? false
        }
        let preferencesStore = savePreferencesStore
        gifExportCoordinator.sourceAccessProvider = { url in
            if url.startAccessingSecurityScopedResource() {
                return { url.stopAccessingSecurityScopedResource() }
            }
            if FileManager.default.isReadableFile(atPath: url.path) { return {} }
            guard case let .authorized(directoryURL, stopAccessing) = preferencesStore.resolveAuthorizedDirectory()
            else {
                return nil
            }
            guard Self.isInsideDirectory(url, directoryURL) else {
                stopAccessing()
                return nil
            }
            return stopAccessing
        }
        gifExportCoordinator.onStateChanged = { [weak self] in
            self?.statusBarController?.refreshMenu()
        }
        gifExportCoordinator.onStatusMessage = { [weak self] message in
            self?.statusBarController?.showTransientStatusTooltip(message)
        }
        gifExportCoordinator.onError = { [weak self] title, message in
            self?.showAlert(title: title, message: message)
        }
        gifExportCoordinator.cleanOrphanPartials()
    }

    private static func isInsideDirectory(_ fileURL: URL, _ directoryURL: URL) -> Bool {
        let directoryPath = directoryURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
        return filePath.hasPrefix(prefix)
    }

    func configureGIFExportMenu(in controller: StatusBarController) {
        controller.onExportLastRecordingGIF = { [weak self] in
            guard let self, let sourceURL = recordingCoordinator.lastSavedURL else { return }
            gifExportCoordinator.exportLastRecording(from: sourceURL)
        }
        controller.onChooseVideoForGIF = { [weak self] in
            self?.gifExportCoordinator.chooseVideoAndExport()
        }
    }
}
