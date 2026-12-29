import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class PendingRecordingSavePanel {
    let panel: NSSavePanel
    let restoreActivation: () -> Void
    var continuation: CheckedContinuation<URL?, Never>?
    var isCompleted = false

    init(panel: NSSavePanel, restoreActivation: @escaping () -> Void) {
        self.panel = panel
        self.restoreActivation = restoreActivation
    }

    func complete(_ url: URL?) {
        guard !isCompleted, let continuation else { return }
        isCompleted = true
        self.continuation = nil
        let restore = restoreActivation
        restore()
        continuation.resume(returning: url)
    }
}

extension RecordingCoordinator {
    func handleStreamStopped(_ reason: RecordingInterruptionReason, generation: UInt64) {
        guard machine.isCurrent(generation), state == .preparing || state == .recording else { return }
        switch reason {
        case .systemStoppedStream:
            beginGracefulStop(notice: .systemStopped, generation: generation)
        case .permissionRevoked:
            onPermissionDenied?()
            beginGracefulStop(
                notice: .warningInterruption,
                generation: generation,
                zeroFrameInterruption: (
                    .permissionRevoked,
                    L10n.tr("record.status.permissionRevoked")
                )
            )
        case .displayDisconnected:
            beginGracefulStop(
                notice: .warningInterruption,
                generation: generation,
                zeroFrameInterruption: (
                    .displayDisconnected,
                    L10n.tr("record.status.displayDisconnected")
                )
            )
        case .cancelledByUser:
            cancelRecording()
        case .budgetReached:
            beginGracefulStop(notice: .budget, generation: generation)
        case .writerFailed, .failed:
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.markInterrupted(reason, generation: generation)
            onStateChanged?()
            onErrorMessage?(L10n.tr("record.error.streamFailed"))
        }
    }

    func beginGracefulStop(
        notice: RecordingCompletionNotice,
        generation: UInt64,
        zeroFrameInterruption: (reason: RecordingInterruptionReason, message: String)? = nil
    ) {
        guard machine.requestStop(generation: generation) else { return }
        invalidateTimer()
        activeSource?.stop()
        self.zeroFrameInterruption = zeroFrameInterruption
        activeHUD?.dismiss()
        activeHUD = nil
        onStateChanged?()
        finishTask = Task { [weak self] in
            await self?.finishAndSave(notice: notice, generation: generation)
        }
    }

    func finishAndSave(notice: RecordingCompletionNotice, generation: UInt64) async {
        guard let writer = activeWriter else {
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.markInterrupted(.writerFailed, generation: generation)
            onStateChanged?()
            return
        }
        let result: Result<VideoWriterSummary, Error> = await withCheckedContinuation { continuation in
            writer.finish { finishResult in continuation.resume(returning: finishResult) }
        }
        guard machine.isCurrent(generation), machine.state == .stopping else { return }
        switch result {
        case let .failure(error):
            logger.error("Video writer finish failed: \(error.localizedDescription, privacy: .public)")
            cleanupSessionResources(cancelWriter: true, deletePartial: true)
            machine.markInterrupted(.writerFailed, generation: generation)
            onStateChanged?()
            onErrorMessage?(L10n.tr("record.error.writerFailed"))
        case let .success(summary):
            guard summary.appendedFrameCount > 0 else {
                let fallback = zeroFrameInterruption
                cleanupSessionResources(cancelWriter: true, deletePartial: true)
                if let fallback {
                    machine.markInterrupted(fallback.reason, generation: generation)
                    onStateChanged?()
                    onStatusMessage?(fallback.message)
                } else {
                    machine.resetToIdle()
                    onStateChanged?()
                    onStatusMessage?(L10n.tr("record.status.cancelled"))
                }
                return
            }
            await moveFinalizedToDestination(notice: notice, generation: generation)
        }
    }

    func moveFinalizedToDestination(notice: RecordingCompletionNotice, generation: UInt64) async {
        guard let stagingURL = activeStagingURL else { return }
        switch savePreferencesStore.resolveAuthorizedDirectory() {
        case let .authorized(directoryURL, stopAccessing):
            defer { stopAccessing() }
            let template = savePreferencesStore.load().fileNameTemplate
            guard let targetURL = RecordingFileLifecycle.uniqueMP4URL(
                in: directoryURL,
                template: template,
                date: Date()
            ) else {
                failFinalMove(stagingURL: nil, generation: generation)
                return
            }
            guard hasSufficientDestinationSpace(for: targetURL) else {
                failFinalMove(stagingURL: stagingURL, generation: generation)
                return
            }
            await performFinalMove(
                from: stagingURL, to: targetURL, replacing: false, notice: notice, generation: generation
            )
        case .notConfigured, .staleOrInvalid:
            if isTerminating {
                // Never present a modal save panel during termination; discard cleanly without partial leftovers.
                cleanupSessionResources(cancelWriter: true, deletePartial: true)
                machine.resetToIdle()
                onStateChanged?()
                return
            }
            guard let targetURL = await selectPanelDestinationURL() else {
                cleanupSessionResources(cancelWriter: true, deletePartial: true)
                machine.resetToIdle()
                onStateChanged?()
                onStatusMessage?(L10n.tr("record.status.cancelled"))
                return
            }
            guard hasSufficientDestinationSpace(for: targetURL) else {
                failFinalMove(stagingURL: stagingURL, generation: generation)
                return
            }
            await performFinalMove(
                from: stagingURL, to: targetURL, replacing: true, notice: notice, generation: generation
            )
        }
    }

    private func hasSufficientDestinationSpace(for targetURL: URL) -> Bool {
        let directoryURL = targetURL.deletingLastPathComponent()
        guard let freeBytes = availableDiskBytesProvider(directoryURL) else { return true }
        let minimum = activeConfiguration?.budget.minFreeDiskBytes ?? baseBudget.minFreeDiskBytes
        return freeBytes >= minimum
    }

    func performFinalMove(
        from stagingURL: URL,
        to targetURL: URL,
        replacing: Bool,
        notice: RecordingCompletionNotice,
        generation: UInt64
    ) async {
        let mover = fileMover
        do {
            try await Task.detached(priority: .userInitiated) {
                try mover(stagingURL, targetURL, replacing)
            }.value
            guard machine.isCurrent(generation), machine.state == .stopping else { return }
            cleanupSessionResources(cancelWriter: false, deletePartial: false)
            lastSavedURL = targetURL
            machine.markFinished(generation: generation)
            onStateChanged?()
            onStatusMessage?(completionStatusMessage(for: notice, target: targetURL))
        } catch {
            guard machine.isCurrent(generation), machine.state == .stopping else { return }
            failFinalMove(stagingURL: stagingURL, generation: generation)
        }
    }

    private func failFinalMove(stagingURL: URL?, generation: UInt64) {
        if let stagingURL { fileRemover(stagingURL) }
        cleanupSessionResources(cancelWriter: true, deletePartial: true)
        machine.markInterrupted(.failed, generation: generation)
        onStateChanged?()
        onErrorMessage?(L10n.tr("record.error.saveFailed"))
    }

    private func completionStatusMessage(for notice: RecordingCompletionNotice, target: URL) -> String {
        switch notice {
        case .user:
            L10n.format("record.status.saved", target.lastPathComponent)
        case .budget:
            L10n.format("record.status.budgetSaved", target.lastPathComponent)
        case .systemStopped:
            L10n.format("record.status.systemStoppedSaved", target.lastPathComponent)
        case .warningInterruption:
            L10n.format("record.status.warningSaved", target.lastPathComponent)
        }
    }

    func selectPanelDestinationURL() async -> URL? {
        guard pendingPanel == nil else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.mpeg4Movie]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = RecordingFileLifecycle.defaultFileName()
        panel.title = L10n.tr("record.panel.title")
        panel.prompt = L10n.tr("record.panel.confirm")

        let controller = activationController ?? (panelRunner == nil ? defaultActivationController : nil)
        let previousPolicy = controller?.activateForSavePanel()
        let pending = PendingRecordingSavePanel(panel: panel) { [weak controller] in
            controller?.restoreAfterSavePanel(previousPolicy: previousPolicy)
        }
        pendingPanel = pending
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending.continuation = continuation
                if Task.isCancelled {
                    completePanel(pending, selectedURL: nil)
                    return
                }
                let completion: @MainActor (URL?) -> Void = { [weak self, weak pending] url in
                    guard let self, let pending else { return }
                    completePanel(pending, selectedURL: url)
                }
                if let panelRunner {
                    panelRunner(panel, completion)
                } else {
                    panel.begin { [weak panel] response in
                        Task { @MainActor in
                            guard let panel else { completion(nil); return }
                            completion(response == .OK ? panel.url : nil)
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self, weak pending] in
                guard let self, let pending else { return }
                completePanel(pending, selectedURL: nil)
            }
        }
    }

    func completePanel(_ pending: PendingRecordingSavePanel, selectedURL: URL?) {
        guard pendingPanel === pending, !pending.isCompleted else { return }
        pendingPanel = nil
        pending.complete(selectedURL)
    }

    func startTimer() {
        invalidateTimer()
        guard automaticallySchedulesTimer else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleTimerTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        budgetTimer = timer
    }

    func invalidateTimer() {
        budgetTimer?.invalidate()
        budgetTimer = nil
    }

    func handleTimerTick() {
        guard state == .preparing || state == .recording, let stagingURL = activeStagingURL else { return }
        let budget = activeConfiguration?.budget ?? baseBudget
        let elapsed = recordingStartedClock.map { max(0, clock() - $0) } ?? 0
        let fileBytes = max(0, fileSizeProvider(stagingURL) ?? 0)
        let durationRatio = budget.maxDuration > 0 ? elapsed / budget.maxDuration : 0
        let sizeRatio = budget.maxFileBytes > 0 ? Double(fileBytes) / Double(budget.maxFileBytes) : 0

        if !budgetWarningFired, max(durationRatio, sizeRatio) >= budget.warningFraction {
            budgetWarningFired = true
            onStatusMessage?(L10n.tr("record.status.budgetWarning"))
        }
        activeHUD?.update(elapsed: elapsed, isWarning: budgetWarningFired, isPreparing: state == .preparing)

        let durationExceeded = budget.maxDuration > 0 && elapsed >= budget.maxDuration
        let sizeExceeded = budget.maxFileBytes > 0 && fileBytes >= budget.maxFileBytes
        if durationExceeded || sizeExceeded, !budgetStopTriggered, state == .recording {
            budgetStopTriggered = true
            beginGracefulStop(notice: .budget, generation: machine.generation)
        }
    }
}
