import AppKit

extension AppDelegate {
    func setupUpdateService() {
        updateService.onStateChanged = { [weak self] in
            self?.statusBarController?.refreshMenu()
        }
        updateService.onAutomaticUpdateFound = { [weak self] update in
            // 后台自动检查只发非模态提示与菜单入口，不弹窗抢占用户当前工作焦点。
            self?.statusBarController?.showTransientStatusTooltip(
                "发现新版本 v\(update.displayVersion)，可从菜单栏下载更新"
            )
        }
        updateService.onManualResult = { [weak self] result in
            switch result {
            case let .updateAvailable(update):
                self?.presentPrompt(.updateAvailable(update), withRetry: true)
            case let .upToDate(version):
                self?.presentPrompt(.upToDate(version: version))
            case let .requiresNewerSystem(version, minimumSystem):
                self?.presentPrompt(.requiresNewerSystem(version: version, minimumSystem: minimumSystem))
            case let .failed(message):
                self?.presentPrompt(.failed(message: message), withRetry: true)
            }
        }
        updateService.start()
    }

    func bindUpdateMenuCallbacks(_ controller: StatusBarController) {
        controller.onCheckForUpdates = { [weak self] in self?.runManualUpdateCheck() }
        controller.onToggleAutoCheckUpdates = { [weak self] in
            guard let self else { return }
            updateService.setAutoCheckEnabled(!updateService.autoCheckEnabled)
        }
        controller.onShowAvailableUpdate = { [weak self] in
            self?.presentAvailableUpdatePrompt()
        }
    }

    func runManualUpdateCheck() {
        Task { [weak self] in
            await self?.updateService.checkForUpdatesManually()
        }
    }

    func presentAvailableUpdatePrompt() {
        guard let update = updateService.availableUpdate else { return }
        presentPrompt(.updateAvailable(update))
    }

    private func presentPrompt(_ presentation: UpdatePromptPresentation, withRetry: Bool = false) {
        if updatePromptController == nil {
            updatePromptController = UpdatePromptWindowController()
        }
        let retry: (() -> Void)? = withRetry ? { [weak self] in self?.runManualUpdateCheck() } : nil
        updatePromptController?.present(presentation, retryHandler: retry)
    }
}
