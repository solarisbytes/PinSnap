import Foundation

private final class QuitMoveOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var value: URL?

    func store(_ url: URL) {
        lock.withLock { value = url }
    }

    var movedURL: URL? { lock.withLock { value } }
}

extension RecordingCoordinator {
    func cleanOrphanPartials() {
        _ = try? RecordingFileLifecycle.makeStagingDirectory(stagingDirectoryURL)
        RecordingFileLifecycle.cleanOrphanPartials(in: stagingDirectoryURL)
    }

    func surfaceHUD() {
        activeHUD?.surface()
    }

    func excludedWindowsDidChange() {
        guard isSessionActive else { return }
        activeSource?.updateExcludedWindowNumbers(currentExcludedWindowNumbers(extra: []))
    }

    func currentExcludedWindowNumbers(extra: [Int]) -> [Int] {
        var numbers = Set(extra.filter { $0 > 0 })
        numbers.formUnion((activeHUD?.windowNumbers ?? []).filter { $0 > 0 })
        numbers.formUnion((extraExcludedWindowNumbersProvider?() ?? []).filter { $0 > 0 })
        return Array(numbers).sorted()
    }

    func cleanupSessionResources(cancelWriter: Bool, deletePartial: Bool) {
        invalidateTimer()
        activeSource?.stop()
        activeSource = nil
        if cancelWriter { activeWriter?.cancel() }
        activeWriter = nil
        if deletePartial, let staging = activeStagingURL { fileRemover(staging) }
        activeStagingURL = nil
        activeHUD?.dismiss()
        activeHUD = nil
        activeConfiguration = nil
        recordingStartedClock = nil
        zeroFrameInterruption = nil
        pendingPanel?.complete(nil, closePanel: true)
        pendingPanel = nil
    }

    func prepareStartConfiguration(
        request: RecordScreenRequest
    ) -> (RecordingConfiguration, RecordingGeometry)? {
        guard !isScrollCaptureActiveProvider() else {
            onErrorMessage?(L10n.tr("record.error.conflict"))
            return nil
        }
        guard isPermissionGrantedProvider() else {
            onPermissionDenied?()
            return nil
        }
        let config = preferencesStore.makeConfiguration(budget: baseBudget)
        guard let geometry = config.makeGeometry(
            localSelectionRect: request.localSelectionRect,
            screenSize: request.screenFrame.size,
            pixelSize: request.screenPixelSize
        ) else {
            onErrorMessage?(L10n.tr("record.error.selectionTooSmall"))
            return nil
        }
        do {
            _ = try RecordingFileLifecycle.makeStagingDirectory(stagingDirectoryURL)
        } catch {
            onErrorMessage?(L10n.tr("record.error.diskSpace"))
            return nil
        }
        let freeBytes = availableDiskBytesProvider(stagingDirectoryURL)
        if let freeBytes, freeBytes < config.budget.minFreeDiskBytes {
            onErrorMessage?(L10n.tr("record.error.diskSpace"))
            return nil
        }
        return (config, geometry)
    }

    /// Best-effort graceful stop at quit with a short bounded wait. Silent bookmark destination only; interactive
    /// save-panel destinations are never shown during quit (staging partial is deleted cleanly instead).
    func handleApplicationTermination() {
        guard !isTerminating else { return }
        isTerminating = true
        if state == .preparing || state == .cancelling {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.resetToIdle()
            onStateChanged?()
            return
        }
        guard state == .recording || state == .stopping else { return }
        prepareForTerminationStop()

        guard let writer = activeWriter, let stagingURL = activeStagingURL,
              case let .authorized(directoryURL, stopAccessing) = savePreferencesStore.resolveAuthorizedDirectory()
        else {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.resetToIdle()
            onStateChanged?()
            return
        }
        defer { stopAccessing() }
        guard let targetURL = RecordingFileLifecycle.uniqueMP4URL(
            in: directoryURL,
            template: savePreferencesStore.load().fileNameTemplate,
            date: Date()
        ) else {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.resetToIdle()
            onStateChanged?()
            return
        }
        runBoundedTerminationMove(writer: writer, stagingURL: stagingURL, targetURL: targetURL)
    }

    private func prepareForTerminationStop() {
        if state == .recording {
            machine.requestStop(generation: machine.generation)
            invalidateTimer()
            activeSource?.stop()
            activeHUD?.dismiss()
            activeHUD = nil
        }
        onStateChanged?()
    }

    private func runBoundedTerminationMove(
        writer: any VideoWriting,
        stagingURL: URL,
        targetURL: URL
    ) {
        let generation = machine.generation
        let semaphore = DispatchSemaphore(value: 0)
        let outcome = QuitMoveOutcome()
        let mover = fileMover
        let remover = fileRemover
        writer.finish { result in
            defer { semaphore.signal() }
            if case let .success(summary) = result, summary.appendedFrameCount > 0 {
                do {
                    try mover(stagingURL, targetURL, false)
                    outcome.store(targetURL)
                } catch {
                    remover(stagingURL)
                }
            } else {
                remover(stagingURL)
            }
        }

        let finishedInTime = semaphoreWaiter(semaphore, terminationWaitTimeout)
        if finishedInTime, let movedURL = outcome.movedURL {
            cleanupSessionResources(cancelWriter: false, deletePartial: false)
            lastSavedURL = movedURL
            machine.markFinished(generation: generation)
            onStateChanged?()
        } else {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.markInterrupted(.failed, generation: generation)
            onStateChanged?()
        }
    }
}
