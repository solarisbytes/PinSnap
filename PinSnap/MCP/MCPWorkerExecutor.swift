import CoreGraphics
import Foundation

/// Nonisolated capture/OCR/scale/encode execution. Runs on detached worker tasks, hopping to MainActor only
/// for fresh screen/window snapshots and permission/session state checks. Never touches clipboard, disk, or history.
enum MCPWorkerExecutor {
    private struct PreflightState {
        let permissionGranted: Bool
        let sessionActive: Bool
        let context: MCPScreenContext
        let exclusions: [Int]
    }

    private struct TargetRequest {
        let displayID: UInt32
        let rect: MCPRegionInput?
    }

    private enum PreCaptureResult {
        case ready(snapshot: CaptureScreenSnapshot, exclusions: [Int])
        case failure(MCPToolWorkerOutcome)
    }

    static func runCaptureOrOCR(
        dependencies: MCPToolWorkerDependencies,
        input: MCPToolInput,
        negotiatedVersion: String,
        captureEmitsStructured: Bool
    ) async -> MCPToolWorkerOutcome {
        guard let target = targetRequest(from: input) else { return .cancelled }
        let preflightResult = await preflight(dependencies: dependencies, target: target)
        guard case let .ready(snapshot, exclusions) = preflightResult else {
            if case let .failure(outcome) = preflightResult { return outcome }
            return .cancelled
        }
        let capturedResult = await captureSource(
            dependencies: dependencies,
            snapshot: snapshot,
            rect: target.rect,
            exclusions: exclusions
        )
        guard case let .image(captured) = capturedResult else {
            if case let .failure(outcome) = capturedResult { return outcome }
            return .cancelled
        }
        if Task.isCancelled { return .cancelled }
        guard await isSessionStillActive(dependencies) else {
            return screenInactiveOutcome()
        }
        if case let .ocrScreen(ocr) = input {
            return await runOCR(
                dependencies: dependencies,
                image: captured,
                displayID: ocr.displayID,
                negotiatedVersion: negotiatedVersion
            )
        }
        let regionPoints = target.rect?.dictionary() ?? [
            "x": 0.0, "y": 0.0,
            "width": Double(snapshot.frame.width),
            "height": Double(snapshot.frame.height)
        ]
        guard case let .captureScreen(capture) = input else { return .cancelled }
        let outcome = runCaptureEncode(
            dependencies: dependencies,
            job: CaptureRenderJob(
                image: captured,
                capture: capture,
                regionPoints: regionPoints,
                negotiatedVersion: negotiatedVersion,
                captureEmitsStructured: captureEmitsStructured
            )
        )
        guard await isSessionStillActive(dependencies) else {
            return screenInactiveOutcome()
        }
        return outcome
    }

    private static func targetRequest(from input: MCPToolInput) -> TargetRequest? {
        switch input {
        case let .captureScreen(capture):
            TargetRequest(displayID: capture.displayID, rect: capture.rect)
        case let .ocrScreen(ocr):
            TargetRequest(displayID: ocr.displayID, rect: ocr.rect)
        case .listDisplays:
            nil
        }
    }

    private static func preflight(
        dependencies: MCPToolWorkerDependencies,
        target: TargetRequest
    ) async -> PreCaptureResult {
        let state = await MainActor.run { () -> PreflightState in
            let context = dependencies.snapshotProvider.currentContext()
            let extra = dependencies.extraExclusionProvider()
            let windows = Set((context.windowNumbers + extra).filter { $0 > 0 }).sorted()
            return PreflightState(
                permissionGranted: dependencies.permissionProvider.isGranted,
                sessionActive: dependencies.sessionStateProvider.isSessionActive,
                context: context,
                exclusions: windows
            )
        }
        guard state.permissionGranted else {
            return .failure(.result(MCPToolResultFormatting.toolErrorData(
                code: "screen_recording_permission_denied",
                message: "Enable PinSnap in System Settings > Privacy & Security > Screen Recording, then retry."
            )))
        }
        guard state.sessionActive else {
            return .failure(.result(MCPToolResultFormatting.toolErrorData(
                code: "screen_locked_or_inactive",
                message: "Screen is locked or session is inactive; retry after unlocking."
            )))
        }
        guard let snapshot = state.context.snapshots.first(where: { $0.displayID == target.displayID }) else {
            return .failure(.result(MCPToolResultFormatting.toolErrorData(
                code: "display_not_found",
                message: "Display ID is not currently connected. Call list_displays for current display IDs."
            )))
        }
        if let rect = target.rect {
            let width = Double(snapshot.frame.width)
            let height = Double(snapshot.frame.height)
            guard rect.originX + rect.width <= width, rect.originY + rect.height <= height else {
                return .failure(.result(MCPToolResultFormatting.toolErrorData(
                    code: "invalid_region",
                    message: "Requested rect exceeds display point bounds. Choose a smaller region inside bounds.",
                    context: ["bounds": ["width": width, "height": height]]
                )))
            }
        }
        return .ready(snapshot: snapshot, exclusions: state.exclusions)
    }

    private enum CaptureResult {
        case image(CGImage)
        case failure(MCPToolWorkerOutcome)
    }

    private static func captureSource(
        dependencies: MCPToolWorkerDependencies,
        snapshot: CaptureScreenSnapshot,
        rect: MCPRegionInput?,
        exclusions: [Int]
    ) async -> CaptureResult {
        let pixelSize = CGSize(
            width: (snapshot.frame.width * snapshot.scale).rounded(),
            height: (snapshot.frame.height * snapshot.scale).rounded()
        )
        do {
            try Task.checkCancellation()
            let image: CGImage = if let rect {
                try await dependencies.screenCapturer.captureRegion(
                    displayID: snapshot.displayID,
                    localSelectionRect: MCPToolInputValidator.localAppKitRect(
                        for: rect,
                        screenPointHeight: snapshot.frame.height
                    ),
                    screenSize: snapshot.frame.size,
                    screenPixelSize: pixelSize,
                    excludingWindowNumbers: exclusions
                )
            } else {
                try await dependencies.screenCapturer.captureFullScreen(
                    displayID: snapshot.displayID,
                    pixelSize: pixelSize,
                    excludingWindowNumbers: exclusions
                )
            }
            try Task.checkCancellation()
            guard isWithinPixelCaps(image) else {
                return .failure(.result(MCPToolResultFormatting.toolErrorData(
                    code: "output_too_large",
                    message: "Captured image exceeds pixel limits; choose a smaller rect."
                )))
            }
            return .image(image)
        } catch {
            if Task.isCancelled || error is CancellationError { return .failure(.cancelled) }
            let stillGranted = await MainActor.run { dependencies.permissionProvider.isGranted }
            if !stillGranted {
                return .failure(.result(MCPToolResultFormatting.toolErrorData(
                    code: "screen_recording_permission_denied",
                    message: "Screen Recording permission was revoked. Re-enable it in System Settings."
                )))
            }
            return .failure(.result(MCPToolResultFormatting.toolErrorData(
                code: "capture_failed",
                message: "Screen capture failed. Retry or capture a smaller region."
            )))
        }
    }

    private struct CaptureRenderJob {
        let image: CGImage
        let capture: MCPCaptureScreenInput
        let regionPoints: [String: Any]
        let negotiatedVersion: String
        let captureEmitsStructured: Bool
    }

    private static func isSessionStillActive(_ dependencies: MCPToolWorkerDependencies) async -> Bool {
        if Task.isCancelled { return false }
        return await MainActor.run { dependencies.sessionStateProvider.isSessionActive }
    }

    private static func screenInactiveOutcome() -> MCPToolWorkerOutcome {
        .result(MCPToolResultFormatting.toolErrorData(
            code: "screen_locked_or_inactive",
            message: "Screen is locked or session is inactive; retry after unlocking."
        ))
    }

    private static func isWithinPixelCaps(_ image: CGImage) -> Bool {
        let sourceW = image.width
        let sourceH = image.height
        return sourceW > 0 && sourceH > 0
            && sourceW <= PasteboardService.maxImageDimension
            && sourceH <= PasteboardService.maxImageDimension
            && sourceW * sourceH <= PasteboardService.maxImagePixelCount
    }

    private static func runCaptureEncode(
        dependencies: MCPToolWorkerDependencies,
        job: CaptureRenderJob
    ) -> MCPToolWorkerOutcome {
        let capture = job.capture
        let image = job.image
        let sourceW = image.width
        let sourceH = image.height
        let scaleFactor = min(1.0, Double(capture.maxLongEdge) / Double(max(sourceW, sourceH)))
        let targetW = max(1, Int((Double(sourceW) * scaleFactor).rounded()))
        let targetH = max(1, Int((Double(sourceH) * scaleFactor).rounded()))
        let finalImage: CGImage
        if targetW != sourceW || targetH != sourceH {
            guard let resized = dependencies.imageResizer(image, CGSize(width: targetW, height: targetH)) else {
                return .result(MCPToolResultFormatting.toolErrorData(
                    code: "capture_failed",
                    message: "Image resize failed."
                ))
            }
            finalImage = resized
        } else {
            finalImage = image
        }
        if Task.isCancelled { return .cancelled }
        guard let encoded = try? dependencies.imageEncoder(
            finalImage,
            capture.format.exportFormat,
            capture.jpegQuality
        ) else {
            return .result(MCPToolResultFormatting.toolErrorData(
                code: "capture_failed",
                message: "Image encoding failed. Try JPEG format or a lower maxLongEdge."
            ))
        }
        return makeCaptureOutput(encoded: encoded, finalImage: finalImage, job: job, sourceW: sourceW, sourceH: sourceH)
    }

    private static func makeCaptureOutput(
        encoded: Data,
        finalImage: CGImage,
        job: CaptureRenderJob,
        sourceW: Int,
        sourceH: Int
    ) -> MCPToolWorkerOutcome {
        let capture = job.capture
        guard encoded.count <= MCPToolResultFormatting.maxEncodedBytes else {
            return .result(MCPToolResultFormatting.toolErrorData(
                code: "output_too_large",
                message: "Encoded image exceeds 8 MiB. Use a lower maxLongEdge, a smaller rect, or format jpeg.",
                context: [
                    "pixelWidth": finalImage.width,
                    "pixelHeight": finalImage.height,
                    "maxBytes": MCPToolResultFormatting.maxEncodedBytes
                ]
            ))
        }
        let metadata: [String: Any] = [
            "displayID": NSNumber(value: capture.displayID),
            "format": capture.format.rawValue,
            "mimeType": capture.format.mimeType,
            "sourcePixelWidth": sourceW,
            "sourcePixelHeight": sourceH,
            "pixelWidth": finalImage.width,
            "pixelHeight": finalImage.height,
            "byteCount": encoded.count,
            "regionPoints": job.regionPoints
        ]
        let content: [[String: Any]] = [
            ["type": "image", "data": encoded.base64EncodedString(), "mimeType": capture.format.mimeType],
            ["type": "text", "text": MCPJSONRPC.compactJSONString(metadata)]
        ]
        let includeStructured = job.negotiatedVersion == "2025-06-18" && job.captureEmitsStructured
        return .result(MCPToolResultFormatting.callToolResultData(
            content: content,
            structuredContent: includeStructured ? metadata : nil,
            isError: false
        ))
    }
}

extension MCPWorkerExecutor {
    private static func runOCR(
        dependencies: MCPToolWorkerDependencies,
        image: CGImage,
        displayID: UInt32,
        negotiatedVersion: String
    ) async -> MCPToolWorkerOutcome {
        let rawText: String
        do {
            rawText = try await dependencies.ocrRecognizer.recognizeText(in: image, priority: .userInitiated)
        } catch OCRError.noTextFound {
            rawText = ""
        } catch {
            if Task.isCancelled || error is CancellationError { return .cancelled }
            return .result(MCPToolResultFormatting.toolErrorData(
                code: "ocr_failed",
                message: "On-device OCR failed. Retry or capture a clearer region."
            ))
        }
        if Task.isCancelled { return .cancelled }
        guard await isSessionStillActive(dependencies) else {
            return screenInactiveOutcome()
        }
        let truncatedResult = MCPToolResultFormatting.truncateOCR(rawText)
        let text = truncatedResult.text
        let metadata: [String: Any] = [
            "isEmpty": NSNumber(value: text.isEmpty),
            "truncated": NSNumber(value: truncatedResult.truncated),
            "characterCount": text.count,
            "displayID": NSNumber(value: displayID),
            "pixelWidth": image.width,
            "pixelHeight": image.height
        ]
        var structured = metadata
        structured["text"] = text
        let content: [[String: Any]] = [
            ["type": "text", "text": text],
            ["type": "text", "text": MCPJSONRPC.compactJSONString(metadata)]
        ]
        return .result(MCPToolResultFormatting.callToolResultData(
            content: content,
            structuredContent: negotiatedVersion == "2025-06-18" ? structured : nil,
            isError: false
        ))
    }
}
