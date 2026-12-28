import AppKit

extension AppDelegate {
    func setupUpdateService() {
        cleanupStaleUpdateStagingDirectories()
        _ = updateCoordinator()
        updateService.onStateChanged = { [weak self] in
            self?.statusBarController?.refreshMenu()
        }
        updateService.onAutomaticUpdateFound = { [weak self] update in
            // Background auto-checks only show non-modal notices and menu entries, never stealing focus with a modal
            // dialog.
            self?.statusBarController?.showTransientStatusTooltip(
                L10n.format("update.autoFoundTooltip", update.displayVersion)
            )
        }
        updateService.onManualResult = { [weak self] result in
            guard let self, updateInstallCoordinator?.isBusy != true else { return }
            switch result {
            case let .updateAvailable(update):
                presentPrompt(.updateAvailable(update), withRetry: true)
            case let .upToDate(version):
                presentPrompt(.upToDate(version: version))
            case let .requiresNewerSystem(version, minimumSystem):
                presentPrompt(.requiresNewerSystem(version: version, minimumSystem: minimumSystem))
            case let .failed(message):
                presentPrompt(.failed(message: message), withRetry: true)
            }
        }
        updateService.start()
    }

    func bindUpdateMenuCallbacks(_ controller: StatusBarController) {
        controller.onCheckForUpdates = { [weak self] in self?.runManualUpdateCheck() }
        controller.onToggleAutoCheckUpdates = { [weak self] in
            guard let self, updateInstallCoordinator?.isBusy != true else { return }
            updateService.setAutoCheckEnabled(!updateService.autoCheckEnabled)
        }
        controller.onShowAvailableUpdate = { [weak self] in
            self?.presentAvailableUpdatePrompt()
        }
    }

    func runManualUpdateCheck() {
        guard updateInstallCoordinator?.isBusy != true else { return }
        Task { [weak self] in
            await self?.updateService.checkForUpdatesManually()
        }
    }

    func presentAvailableUpdatePrompt() {
        guard updateInstallCoordinator?.isBusy != true,
              let update = updateService.availableUpdate else { return }
        presentPrompt(.updateAvailable(update))
    }

    func installAvailableUpdate(_ update: ValidatedReleaseUpdate) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        updateCoordinator().start(update: update)
    }

    func cancelUpdateInstallation(restorePrompt: Bool) {
        updateInstallCoordinator?.cancel(restorePrompt: restorePrompt)
    }

    func cleanupStaleUpdateStagingDirectories() {
        let targetAppURL = Bundle.main.bundleURL
        let otherInstancesRunning = NSRunningApplication
            .runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard !otherInstancesRunning, targetAppURL.lastPathComponent == "PinSnap.app" else { return }
        let directory = targetAppURL.deletingLastPathComponent()
        _ = Task.detached(priority: .utility) {
            UpdateInstaller().cleanupStaleStagingDirectories(in: directory, targetAppURL: targetAppURL)
        }
    }

    @discardableResult
    func updateCoordinator() -> UpdateInstallCoordinator {
        if let updateInstallCoordinator { return updateInstallCoordinator }
        let coordinator = UpdateInstallCoordinator(terminateApplication: { [weak self] in
            guard let self else {
                NSApp.terminate(nil)
                return
            }
            isRelaunching = true
            NSApp.terminate(nil)
        })
        bindUpdateCoordinator(coordinator)
        updateInstallCoordinator = coordinator
        return coordinator
    }

    private func bindUpdateCoordinator(_ coordinator: UpdateInstallCoordinator) {
        coordinator.onStateChanged = { [weak self] in
            self?.statusBarController?.refreshMenu()
        }
        coordinator.onStatus = { [weak self] update, status, canCancel in
            self?.updatePromptController?.presentInstalling(
                update: update,
                status: status.message,
                progress: status.downloadProgress,
                canCancel: canCancel
            )
        }
        coordinator.onRestarting = { [weak self] update in
            self?.updatePromptController?.presentRestarting(version: update.displayVersion)
        }
        coordinator.onFailure = { [weak self] update, message in
            self?.updatePromptController?.presentInstallFailure(
                message: message,
                update: update,
                retryHandler: { [weak self] in self?.installAvailableUpdate(update) }
            )
        }
        coordinator.onCancelled = { [weak self] update, restorePrompt in
            guard restorePrompt else { return }
            self?.updatePromptController?.present(.updateAvailable(update))
        }
        coordinator.onQuarantineGuidance = { [weak self] _, targetURL, openSettings in
            guard let self else { return false }
            let controller = quarantineGuidanceController ?? QuarantineGuidanceWindowController()
            quarantineGuidanceController = controller
            return await controller.present(
                command: GatekeeperQuarantine.removalCommand(for: targetURL),
                onOpenSystemSettings: openSettings
            )
        }
        coordinator.openQuarantineSettings = { [weak self] in
            self?.openPrivacyAndSecurityPane()
        }
        coordinator.dismissQuarantineGuidance = { [weak self] in
            self?.quarantineGuidanceController?.dismissAndCancel()
        }
        coordinator.onRollbackRestored = { [weak self] _, message in
            self?.updatePromptController?.presentRollbackRestored(message: message)
        }
    }

    private func openPrivacyAndSecurityPane() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Security")
        else { return }
        NSWorkspace.shared.open(url)
    }

    private func presentPrompt(_ presentation: UpdatePromptPresentation, withRetry: Bool = false) {
        guard updateInstallCoordinator?.isBusy != true else { return }
        if updatePromptController == nil {
            updatePromptController = UpdatePromptWindowController(installHandler: { [weak self] update in
                self?.installAvailableUpdate(update)
            })
            updatePromptController?.onCancelInstall = { [weak self] restorePrompt in
                self?.cancelUpdateInstallation(restorePrompt: restorePrompt)
            }
        }
        let retry: (() -> Void)? = withRetry ? { [weak self] in self?.runManualUpdateCheck() } : nil
        updatePromptController?.present(presentation, retryHandler: retry)
    }
}
