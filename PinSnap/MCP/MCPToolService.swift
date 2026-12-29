import CoreGraphics
import Foundation

protocol MCPToolExecuting: Sendable {
    func callTool(input: MCPToolInput, negotiatedVersion: String) async -> Data
    func cancelAllActive() async
}

/// Orchestrates the 3 headless tools with max-2 active slots, a 60-second tool execution deadline, and a
/// 4-lingering-worker abandonment cap. All slot/lifetime bookkeeping runs on this actor without reentrancy gaps.
actor MCPToolService: MCPToolExecuting {
    static let maxActiveSlots = 2
    static let maxLingeringWorkers = 4
    static let defaultToolTimeout: TimeInterval = 60

    private struct AttemptEntry {
        var releasedSlot = false
        var isLingering = false
        var continuation: CheckedContinuation<MCPToolWorkerOutcome, Never>?
        var worker: Task<Void, Never>?
        var timeoutHandle: (any MCPTaskCancellable)?
    }

    private let workerDependencies: MCPToolWorkerDependencies
    private let timeoutScheduler: any MCPTimeoutScheduling
    private let toolTimeoutSeconds: TimeInterval
    private let captureEmitsStructured: Bool

    private var activeSlots = 0
    private var lingeringCount = 0
    private var attempts: [UUID: AttemptEntry] = [:]

    init(
        screenCapturer: any ScreenCapturing,
        ocrRecognizer: any OCRRecognizing,
        permissionProvider: any ScreenCapturePermissionProviding,
        snapshotProvider: any ScreenSnapshotProviding,
        sessionStateProvider: any ScreenSessionStateProviding,
        extraExclusionProvider: @escaping @MainActor @Sendable () -> [Int] = { [] },
        imageEncoder: @escaping @Sendable (CGImage, ImageExportFormat, Double) throws -> Data = {
            try ImageExportEncoder.encode($0, format: $1, quality: $2)
        },
        imageResizer: @escaping @Sendable (CGImage, CGSize) -> CGImage? = {
            RenderEngine.renderResized(image: $0, targetPixelSize: $1)
        },
        timeoutScheduler: any MCPTimeoutScheduling = MCPRealTimeoutScheduler(),
        toolTimeoutSeconds: TimeInterval = MCPToolService.defaultToolTimeout,
        captureScreenEmitsStructured: Bool = MCPToolCatalog.captureScreenEmitsStructuredContent
    ) {
        workerDependencies = MCPToolWorkerDependencies(
            screenCapturer: screenCapturer,
            ocrRecognizer: ocrRecognizer,
            permissionProvider: permissionProvider,
            snapshotProvider: snapshotProvider,
            sessionStateProvider: sessionStateProvider,
            extraExclusionProvider: extraExclusionProvider,
            imageEncoder: imageEncoder,
            imageResizer: imageResizer
        )
        self.timeoutScheduler = timeoutScheduler
        self.toolTimeoutSeconds = toolTimeoutSeconds
        captureEmitsStructured = captureScreenEmitsStructured
    }

    func callTool(input: MCPToolInput, negotiatedVersion: String) async -> Data {
        if case .listDisplays = input {
            return await MCPListDisplaysBuilder.build(
                dependencies: workerDependencies,
                negotiatedVersion: negotiatedVersion
            )
        }
        guard activeSlots < Self.maxActiveSlots else {
            return serverBusyData("Two captures/OCR calls are already running. Retry shortly.")
        }
        guard lingeringCount < Self.maxLingeringWorkers else {
            return serverBusyData("capture engine unresponsive; retry later")
        }
        activeSlots += 1
        let attemptID = UUID()
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<MCPToolWorkerOutcome, Never>) in
                startAttempt(
                    id: attemptID,
                    input: input,
                    negotiatedVersion: negotiatedVersion,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task { await self.abandonAttempt(id: attemptID, outcome: .cancelled) }
        }
        switch outcome {
        case let .result(data):
            return data
        case .timedOut:
            return MCPToolResultFormatting.toolErrorData(
                code: "tool_timeout",
                message: "Tool execution exceeded the 60-second timeout and was cancelled. Retry."
            )
        case .cancelled:
            return MCPToolResultFormatting.toolErrorData(
                code: "cancelled",
                message: "Tool execution was cancelled."
            )
        }
    }

    func cancelAllActive() async {
        for id in Array(attempts.keys) {
            guard let entry = attempts[id] else { continue }
            entry.worker?.cancel()
            if entry.continuation != nil {
                abandonAttempt(id: id, outcome: .cancelled)
            }
        }
    }

    func activeSlotCount() -> Int { activeSlots }
    func lingeringWorkerCount() -> Int { lingeringCount }

    private func serverBusyData(_ message: String) -> Data {
        MCPToolResultFormatting.toolErrorData(
            code: "server_busy",
            message: message
        )
    }

    /// Non-suspending: worker creation, timeout scheduling, and attempt dictionary insertion occur synchronously.
    private func startAttempt(
        id: UUID,
        input: MCPToolInput,
        negotiatedVersion: String,
        continuation: CheckedContinuation<MCPToolWorkerOutcome, Never>
    ) {
        let deps = workerDependencies
        let emitStructured = captureEmitsStructured
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = await MCPWorkerExecutor.runCaptureOrOCR(
                dependencies: deps,
                input: input,
                negotiatedVersion: negotiatedVersion,
                captureEmitsStructured: emitStructured
            )
            await self?.workerDidFinish(id: id, outcome: outcome)
        }
        let timeoutHandle = timeoutScheduler.schedule(after: toolTimeoutSeconds) { [weak self] in
            Task { await self?.handleTimeout(id: id) }
        }
        attempts[id] = AttemptEntry(
            continuation: continuation,
            worker: worker,
            timeoutHandle: timeoutHandle
        )
    }

    private func workerDidFinish(id: UUID, outcome: MCPToolWorkerOutcome) {
        guard var entry = attempts[id] else { return }
        if entry.isLingering { lingeringCount -= 1 }
        releaseActiveSlot(&entry)
        entry.timeoutHandle?.cancel()
        let continuation = entry.continuation
        entry.continuation = nil
        attempts.removeValue(forKey: id)
        continuation?.resume(returning: outcome)
    }

    private func handleTimeout(id: UUID) {
        guard attempts[id]?.continuation != nil else { return }
        abandonAttempt(id: id, outcome: .timedOut)
    }

    /// Releases active slot immediately and keeps entry alive (counted in lingeringCount) until the worker
    /// closure actually returns. Late worker results are ignored because continuation is already nil.
    private func abandonAttempt(id: UUID, outcome: MCPToolWorkerOutcome) {
        guard var entry = attempts[id] else { return }
        releaseActiveSlot(&entry)
        if !entry.isLingering {
            entry.isLingering = true
            lingeringCount += 1
        }
        entry.worker?.cancel()
        entry.timeoutHandle?.cancel()
        let continuation = entry.continuation
        entry.continuation = nil
        attempts[id] = entry
        continuation?.resume(returning: outcome)
    }

    private func releaseActiveSlot(_ entry: inout AttemptEntry) {
        if !entry.releasedSlot {
            entry.releasedSlot = true
            activeSlots -= 1
        }
    }
}
