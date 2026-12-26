import AppKit
import CoreGraphics

extension ScrollCaptureCoordinator {
    func prepareSessionState(for request: ScrollCaptureRequest, copyAsFileEnabled: Bool) {
        phase = .starting
        interruptionReason = nil
        hasCommittedFrame = false
        isLimitReached = false
        isScreenConfigInvalid = false
        hasGapWarning = false
        hasBudgetWarning = false
        isExporting = false
        lastStitchedWidth = request.initialCroppedImage?.width ?? 0
        lastStitchedHeight = request.initialCroppedImage?.height ?? 0
        consecutiveNoOverlapCount = 0
        activeRequest = request
        isCopyAsFileEnabled = copyAsFileEnabled
        pipelineBox = ScrollPipelineBox(
            limits: limits,
            maxConsecutiveNoOverlapFrames: maxConsecutiveNoOverlapFrames
        )
    }

    func presentStartingUI(for request: ScrollCaptureRequest) {
        if showsCaptureUI {
            let border = ScrollCaptureBorderWindow(regionGlobalRect: request.globalSelectionRect)
            let panel = ScrollPreviewPanel(
                anchorRect: request.globalSelectionRect,
                screenVisibleFrame: request.visibleFrame
            )
            bindPanelActions(panel)
            borderWindow = border
            previewPanel = panel
            border.orderFrontRegardless()
            panel.orderFrontRegardless()
        }
        previewPanel?.setExportEnabled(false)
        previewPanel?.setDoneEnabled(false)
        previewPanel?.setContinueVisible(false)
        previewPanel?.setPermissionRecheckVisible(false)
        previewPanel?.updatePreview(
            thumbnail: placeholderThumbnail(from: request.initialCroppedImage),
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.status.starting"),
            isWarning: false
        )
    }

    func doneCapture() {
        guard isActive, !isExporting, hasCommittedFrame,
              phase == .ready || phase == .capturing, pipelineBox != nil
        else { return }
        stopActiveSource()
        let generation = sessionGeneration
        previewPanel?.setDoneEnabled(false)
        doneTask = Task { [weak self] in
            guard let self else { return }
            let outcome: (ScrollStitchStatus?, CGImage?)? = await asyncOnPipeline { box in
                let status = box.pipeline.resolveTentativeOnDone()
                let thumb = box.pipeline.renderThumbnail()
                return (status, thumb)
            }
            guard isCurrentSession(generation), !isExporting, !Task.isCancelled, let outcome else { return }
            if case .limitReached = outcome.0 { isLimitReached = true }
            enterFinished(
                statusText: isLimitReached
                    ? L10n.tr("scroll.status.limitReached")
                    : (hasGapWarning ? L10n.tr("scroll.status.gapWarning") : L10n.tr("scroll.status.done")),
                isWarning: isLimitReached || hasGapWarning,
                thumbnail: outcome.1
            )
        }
    }

    /// Continue from `finished` (or transient interruption): restarts stream and rebases safely on first complete
    /// frame.
    func recheckPermission() {
        guard isActive, !isExporting, case .interrupted(.permissionRevoked) = phase else { return }
        guard isPermissionGrantedProvider?() ?? false else {
            onPermissionGuideRequested?()
            return
        }
        continueCapture(allowPermissionRevoked: true)
    }

    func continueCapture(allowPermissionRevoked: Bool = false) {
        guard isActive, !isExporting, let box = pipelineBox else { return }
        let allowedInFinished = phase == .finished && !isLimitReached && !isScreenConfigInvalid
        let allowedInInterrupted: Bool = if case let .interrupted(reason) = phase {
            if allowPermissionRevoked, reason == .permissionRevoked {
                true
            } else {
                canContinueFromInterrupted(reason)
            }
        } else {
            false
        }
        guard allowedInFinished || allowedInInterrupted else { return }

        processingQueue.sync {
            box.pipeline.requestRebaseOnNextFrame()
        }
        let generation = sessionGeneration
        phase = .ready
        interruptionReason = nil
        previewPanel?.setContinueVisible(false)
        previewPanel?.setPermissionRecheckVisible(false)
        previewPanel?.setExportEnabled(hasCommittedFrame)
        previewPanel?.setDoneEnabled(hasCommittedFrame)
        borderWindow?.setStatusColor(.controlAccentColor)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.status.resumed"),
            isWarning: false
        )
        startSourceTask?.cancel()
        startSourceTask = Task { [weak self] in
            guard let self else { return }
            await launchSource(allowFallback: true, generation: generation)
        }
    }

    func cancel() {
        finishSession(notify: true)
    }

    /// Push hook invoked when toast or delayed-capture overlay windows show or hide.
    func excludedWindowsDidChange() {
        guard isActive, let source = activeSource else { return }
        let generation = sessionGeneration
        exclusionUpdateTask?.cancel()
        exclusionUpdateTask = Task { [weak self, weak source] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, let self, isCurrentSession(generation) else { return }
            source?.updateExcludedWindowNumbers(currentExcludedWindowNumbers())
        }
    }

    func finishSession(notify: Bool) {
        guard isActive else { return }
        phase = .idle
        interruptionReason = nil
        sessionGeneration &+= 1
        removeScreenObserver()
        exclusionUpdateTask?.cancel()
        exclusionUpdateTask = nil
        stopActiveSource()
        startSourceTask?.cancel()
        startSourceTask = nil
        exportTask?.cancel()
        exportTask = nil
        doneTask?.cancel()
        doneTask = nil
        isExporting = false
        isPausedForCleanup()

        let boxToRelease = pipelineBox
        pipelineBox = nil
        if let boxToRelease {
            processingQueue.async { _ = boxToRelease }
        }

        if let panel = previewPanel {
            panel.onCopy = nil
            panel.onPin = nil
            panel.onSavePNG = nil
            panel.onDone = nil
            panel.onContinue = nil
            panel.onPermissionRecheck = nil
            panel.onCancel = nil
            panel.orderOut(nil)
            panel.close()
        }
        previewPanel = nil

        if let border = borderWindow {
            border.orderOut(nil)
            border.close()
        }
        borderWindow = nil
        activeRequest = nil

        if notify {
            onDidEnd?()
        }
    }

    func isPausedForCleanup() {
        hasCommittedFrame = false
        hasBudgetWarning = false
        consecutiveNoOverlapCount = 0
    }

    func handleScreenParametersChanged() {
        guard isActive, let request = activeRequest else { return }
        let matched = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == request.displayID
        }
        guard let screen = matched,
              screen.frame == request.screenFrame,
              abs(screen.backingScaleFactor - request.screenScale) < 0.01
        else {
            enterInterrupted(.displayChanged, statusText: L10n.tr("scroll.status.displayChanged"))
            if let fallbackVisible = NSScreen.screens.first?.visibleFrame, let panel = previewPanel {
                let clamped = PinGeometry.clampFrame(panel.frame, toVisibleScreens: [fallbackVisible])
                panel.setFrame(clamped, display: true)
            }
            return
        }
        if let panel = previewPanel {
            let nextFrame = ScrollPreviewPanel.preferredFrame(
                panelSize: panel.frame.size,
                beside: request.globalSelectionRect,
                in: screen.visibleFrame
            )
            panel.setFrame(nextFrame, display: true)
        }
    }

    func interruptionStatusText(for reason: ScrollInterruptionReason) -> String {
        switch reason {
        case .permissionRevoked:
            L10n.tr("scroll.status.permissionRevoked")
        case .systemStoppedStream:
            L10n.tr("scroll.status.systemStopped")
        case .displayUnavailable, .displayChanged:
            L10n.tr("scroll.status.displayChanged")
        case let .streamError(message):
            message.isEmpty ? L10n.tr("scroll.status.samplingInterrupted") : message
        }
    }

    func canContinueFromInterrupted(_ reason: ScrollInterruptionReason) -> Bool {
        switch reason {
        case .permissionRevoked, .displayChanged, .displayUnavailable:
            false
        case .systemStoppedStream, .streamError:
            true
        }
    }
}
