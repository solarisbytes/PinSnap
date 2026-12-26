import AppKit
import CoreGraphics

extension ScrollCaptureCoordinator {
    func makeStreamSpec(for request: ScrollCaptureRequest) -> ScrollStreamSpec {
        let pixelRect = CoordinateConverter.pixelCropRect(
            forLocalAppKit: request.localSelectionRect,
            screenSize: request.screenFrame.size,
            imagePixelSize: request.screenPixelSize
        )
        let scaleX = request.screenFrame.width > 0 ? request.screenPixelSize.width / request.screenFrame.width : 1
        let scaleY = request.screenFrame.height > 0 ? request.screenPixelSize.height / request.screenFrame.height : 1
        let sourceRect = CGRect(
            x: pixelRect.minX / max(scaleX, 0.01),
            y: pixelRect.minY / max(scaleY, 0.01),
            width: pixelRect.width / max(scaleX, 0.01),
            height: pixelRect.height / max(scaleY, 0.01)
        )
        return ScrollStreamSpec(
            displayID: request.displayID,
            sourceRect: sourceRect,
            width: max(1, Int(pixelRect.width.rounded())),
            height: max(1, Int(pixelRect.height.rounded()))
        )
    }

    func launchSource(allowFallback: Bool, generation: UInt64) async {
        guard isCurrentSession(generation), let request = activeRequest, let box = pipelineBox else { return }
        detachActiveSourceResources()
        let spec = makeStreamSpec(for: request)
        let source = makeSource(
            allowFallback: allowFallback,
            spec: spec,
            excluded: currentExcludedWindowNumbers(),
            request: request
        )
        activeSource = source
        let token = ScrollSourceToken()
        activeSourceToken = token
        let pair = AsyncStream<ScrollSessionUpdate>.makeStream(bufferingPolicy: .bufferingNewest(2))
        updateContinuation = pair.continuation
        let handler = makeScopedFrameHandler(box: box, token: token, continuation: pair.continuation)
        let onEvent = makeSourceEventHandler(token: token, generation: generation)

        do {
            try await source.start(handler: handler, onEvent: onEvent)
        } catch {
            await handleSourceStartFailure(
                error,
                allowFallback: allowFallback,
                generation: generation,
                token: token,
                source: source
            )
            return
        }
        guard isCurrentSession(generation), token.isValid else {
            source.stop()
            return
        }
        startUpdateConsumer(stream: pair.stream, token: token, generation: generation)
    }

    func stopActiveSource() {
        startSourceTask?.cancel()
        detachActiveSourceResources()
    }

    func handleSourceEvent(_ event: ScrollFrameSourceEvent, token: ScrollSourceToken) {
        guard isActive, activeSourceToken === token else { return }
        switch event {
        case .gap:
            hasGapWarning = true
            syncOnPipeline { box in box.pipeline.handleSourceGap() }
            borderWindow?.setStatusColor(.systemOrange)
            previewPanel?.updatePreview(
                thumbnail: nil,
                width: lastStitchedWidth,
                height: lastStitchedHeight,
                status: L10n.tr("scroll.status.gapWarning"),
                isWarning: true
            )
        case let .interrupted(reason):
            enterInterrupted(reason, statusText: interruptionStatusText(for: reason))
        }
    }

    func enterInterrupted(_ reason: ScrollInterruptionReason, statusText: String) {
        guard isActive else { return }
        let alreadySameInterruption = phase == .interrupted(reason)
        stopActiveSource()
        phase = .interrupted(reason)
        interruptionReason = reason
        if reason == .displayChanged || reason == .displayUnavailable {
            isScreenConfigInvalid = true
        }
        borderWindow?.setStatusColor(.systemOrange)
        previewPanel?.setExportEnabled(hasCommittedFrame)
        previewPanel?.setDoneEnabled(false)
        previewPanel?.setContinueVisible(canContinueFromInterrupted(reason))
        previewPanel?.setPermissionRecheckVisible(reason == .permissionRevoked)
        previewPanel?.updatePreview(
            thumbnail: nil,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: statusText,
            isWarning: true
        )
        if reason == .permissionRevoked, !alreadySameInterruption {
            onPermissionRevoked?()
        }
    }

    func enterFinished(statusText: String, isWarning: Bool, thumbnail: CGImage?) {
        guard isActive else { return }
        stopActiveSource()
        phase = .finished
        interruptionReason = nil
        borderWindow?.setStatusColor(isWarning ? .systemOrange : .controlAccentColor)
        previewPanel?.setExportEnabled(hasCommittedFrame)
        previewPanel?.setDoneEnabled(false)
        previewPanel?.setContinueVisible(!isLimitReached && !isScreenConfigInvalid)
        previewPanel?.setPermissionRecheckVisible(false)
        previewPanel?.updatePreview(
            thumbnail: thumbnail,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: statusText,
            isWarning: isWarning
        )
    }

    func handlePipelineUpdate(_ update: ScrollSessionUpdate, token: ScrollSourceToken) {
        guard isActive, activeSourceToken === token, acceptsLiveFrameUpdates else { return }
        if update.width > 0 { lastStitchedWidth = update.width }
        if update.height > 0 { lastStitchedHeight = update.height }
        consecutiveNoOverlapCount = update.consecutiveNoOverlapCount
        if handleTerminalOrMismatchUpdate(update) { return }

        switch update.status {
        case .initialized:
            handleInitializedUpdate(update)
        case let .appended(_, height):
            handleAppendedUpdate(update, height: height)
        case .scrolledUp:
            updatePreviewStatus(L10n.tr("scroll.status.scrolledUp"), warning: false, thumbnail: nil)
        case .noOverlap:
            borderWindow?.setStatusColor(.systemOrange)
            previewPanel?.updatePreview(
                thumbnail: nil,
                width: lastStitchedWidth,
                height: lastStitchedHeight,
                status: hasGapWarning ? L10n.tr("scroll.status.gapWarning") : L10n.tr("scroll.status.realigning"),
                isWarning: true
            )
        case .unchanged:
            break
        case .widthMismatch, .invalidFrame, .allocationFailed, .formatMismatch, .colorSpaceMismatch, .limitReached:
            break
        }
    }

    func markFirstFrameCommitted() {
        guard !hasCommittedFrame else { return }
        hasCommittedFrame = true
        // Release static placeholder immediately so it is not resident in activeRequest for the session.
        activeRequest?.initialCroppedImage = nil
    }

    // MARK: - Source helpers

    private var acceptsLiveFrameUpdates: Bool {
        switch phase {
        case .starting, .ready, .capturing: true
        case .idle, .finished, .interrupted: false
        }
    }

    private func makeSource(
        allowFallback: Bool,
        spec: ScrollStreamSpec,
        excluded: [Int],
        request: ScrollCaptureRequest
    ) -> any ScrollFrameSource {
        if allowFallback {
            return primaryFrameSourceFactory?(spec, excluded)
                ?? SCStreamScrollFrameSource(spec: spec, excludedWindowNumbers: excluded)
        }
        return fallbackFrameSourceFactory?(spec, excluded)
            ?? PollingScrollFrameSource(
                spec: spec,
                localSelectionRect: request.localSelectionRect,
                screenSize: request.screenFrame.size,
                screenPixelSize: request.screenPixelSize,
                screenCaptureService: screenCaptureService,
                pollInterval: pollInterval,
                excludedWindowNumbers: excluded
            )
    }

    private func makeScopedFrameHandler(
        box: ScrollPipelineBox,
        token: ScrollSourceToken,
        continuation: AsyncStream<ScrollSessionUpdate>.Continuation
    ) -> @Sendable (PixelFrameView) -> Void {
        let queue = processingQueue
        return { view in
            guard token.isValid else { return }
            queue.sync {
                guard token.isValid else { return }
                let update = box.pipeline.process(view: view)
                if update.shouldPublishToUI {
                    continuation.yield(update)
                }
            }
        }
    }

    private func makeSourceEventHandler(
        token: ScrollSourceToken,
        generation: UInt64
    ) -> @Sendable (ScrollFrameSourceEvent) -> Void {
        { [weak self] event in
            guard token.isValid else { return }
            Task { @MainActor [weak self] in
                guard let self, token.isValid, isCurrentSession(generation) else { return }
                handleSourceEvent(event, token: token)
            }
        }
    }

    private func detachActiveSourceResources() {
        activeSourceToken?.invalidate()
        activeSourceToken = nil
        activeSource?.stop()
        activeSource = nil
        updateContinuation?.finish()
        updateContinuation = nil
        samplingTask?.cancel()
        samplingTask = nil
    }

    private func startUpdateConsumer(
        stream: AsyncStream<ScrollSessionUpdate>,
        token: ScrollSourceToken,
        generation: UInt64
    ) {
        samplingTask = Task { [weak self] in
            for await update in stream {
                guard !Task.isCancelled, let self, isCurrentSession(generation), token.isValid else { return }
                handlePipelineUpdate(update, token: token)
            }
        }
    }

    private func handleSourceStartFailure(
        _ error: Error,
        allowFallback: Bool,
        generation: UInt64,
        token: ScrollSourceToken,
        source: any ScrollFrameSource
    ) async {
        guard isCurrentSession(generation), token.isValid else {
            source.stop()
            return
        }
        if SCStreamScrollFrameSource.isPermissionRevokedError(error) {
            enterInterrupted(.permissionRevoked, statusText: L10n.tr("scroll.status.permissionRevoked"))
        } else if SCStreamScrollFrameSource.isDisplayNotFoundError(error) {
            enterInterrupted(.displayUnavailable, statusText: L10n.tr("scroll.status.displayChanged"))
        } else if allowFallback {
            logger.warning(
                "SCStream setup failed; activating polling fallback: \(error.localizedDescription, privacy: .public)"
            )
            await launchSource(allowFallback: false, generation: generation)
        } else {
            enterInterrupted(
                .streamError(error.localizedDescription),
                statusText: L10n.tr("scroll.status.samplingInterrupted")
            )
        }
    }

    private func handleTerminalOrMismatchUpdate(_ update: ScrollSessionUpdate) -> Bool {
        let message: String
        switch update.status {
        case .widthMismatch:
            message = L10n.tr("scroll.status.widthMismatch")
        case .invalidFrame:
            message = L10n.tr("scroll.status.invalidFrame")
        case .allocationFailed:
            message = L10n.tr("scroll.status.allocationFailed")
        case .formatMismatch, .colorSpaceMismatch:
            message = L10n.tr("scroll.status.formatMismatch")
        case .limitReached:
            markFirstFrameCommitted()
            isLimitReached = true
            enterFinished(
                statusText: L10n.tr("scroll.status.limitReached"),
                isWarning: true,
                thumbnail: update.thumbnail
            )
            return true
        default:
            return false
        }
        enterInterrupted(.streamError(message), statusText: message)
        return true
    }

    private func handleInitializedUpdate(_ update: ScrollSessionUpdate) {
        markFirstFrameCommitted()
        if update.isLimitReached {
            isLimitReached = true
            enterFinished(
                statusText: L10n.tr("scroll.status.limitReached"),
                isWarning: true,
                thumbnail: update.thumbnail
            )
            return
        }
        phase = .ready
        borderWindow?.setStatusColor(.controlAccentColor)
        previewPanel?.setExportEnabled(true)
        previewPanel?.setDoneEnabled(true)
        previewPanel?.setContinueVisible(false)
        previewPanel?.setPermissionRecheckVisible(false)
        previewPanel?.updatePreview(
            thumbnail: update.thumbnail,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: L10n.tr("scroll.status.scrollDown"),
            isWarning: false
        )
    }

    private func handleAppendedUpdate(_ update: ScrollSessionUpdate, height: Int) {
        markFirstFrameCommitted()
        if update.isLimitReached || height >= update.effectiveMaxHeight {
            isLimitReached = true
            enterFinished(
                statusText: L10n.tr("scroll.status.limitReached"),
                isWarning: true,
                thumbnail: update.thumbnail
            )
            return
        }
        phase = .capturing
        if update.hasGapWarning || hasGapWarning {
            hasGapWarning = true
            updatePreviewStatus(L10n.tr("scroll.status.gapWarning"), warning: true, thumbnail: update.thumbnail)
        } else if height * 5 >= update.effectiveMaxHeight * 4 {
            hasBudgetWarning = true
            let remaining = max(0, update.effectiveMaxHeight - height)
            updatePreviewStatus(
                L10n.format("scroll.status.budgetWarning", remaining),
                warning: true,
                thumbnail: update.thumbnail
            )
        } else {
            updatePreviewStatus(
                L10n.format("scroll.status.stitchedFrames", update.frameCount),
                warning: false,
                thumbnail: update.thumbnail
            )
        }
    }

    private func updatePreviewStatus(_ text: String, warning: Bool, thumbnail: CGImage?) {
        borderWindow?.setStatusColor(warning ? .systemOrange : .controlAccentColor)
        previewPanel?.updatePreview(
            thumbnail: thumbnail,
            width: lastStitchedWidth,
            height: lastStitchedHeight,
            status: text,
            isWarning: warning
        )
    }
}

extension ScrollSessionUpdate {
    var shouldPublishToUI: Bool {
        if case .unchanged = status { return false }
        return true
    }
}
