import CoreGraphics

extension CaptureManager {
    struct SingleScreenCapturePayload {
        let image: CGImage
        let hdrFrames: [CGDirectDisplayID: CapturedFrame]
        let mode: HDRCaptureMode
    }

    /// Evaluated on every capture: OS >= 15, Apple Silicon, and current persisted `hdrCaptureEnabled` preference.
    var isHDRCaptureEligible: Bool {
        let prefsEnabled = preferencesStore?.load().hdrCaptureEnabled ?? false
        let runtimeEligible = hdrRuntimeEligibilityOverride ?? HDRCaptureEligibility(
            osMajorVersion: HDRCaptureEligibility.currentOSMajorVersion,
            isAppleSilicon: HDRCaptureEligibility.currentIsAppleSilicon,
            hdrCaptureEnabled: true
        ).isEligible
        return runtimeEligible && prefsEnabled
    }

    nonisolated static func captureSingleScreenPayload(
        service: ScreenCapturing,
        captureHDR: Bool,
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> SingleScreenCapturePayload {
        if captureHDR {
            let frame = try await PerformanceSignpost.measureAsync("CaptureScreenHDR") {
                try await service.captureFullFrame(
                    displayID: displayID,
                    pixelSize: pixelSize,
                    excludingWindowNumbers: excludingWindowNumbers,
                    hdrPreset: .localDisplay
                )
            }
            try Task.checkCancellation()
            return SingleScreenCapturePayload(image: frame.sdrImage, hdrFrames: [displayID: frame], mode: .hdrRequested)
        }
        let image = try await PerformanceSignpost.measureAsync("CaptureScreen") {
            try await service.captureFullScreen(
                displayID: displayID,
                pixelSize: pixelSize,
                excludingWindowNumbers: excludingWindowNumbers
            )
        }
        try Task.checkCancellation()
        return SingleScreenCapturePayload(image: image, hdrFrames: [:], mode: .sdrOnly)
    }
}

extension CaptureManager {
    func presentHDRDowngradeHintIfNeeded(
        session: CaptureSession?,
        snapshot: CaptureExportSourceSnapshot,
        destination: HDRExportDestination,
        targetFormat: ImageExportFormat?
    ) {
        guard snapshot.mode == .hdrRequested else { return }
        let resolved = snapshot.representation(destination: destination, targetFormat: targetFormat)
        switch resolved {
        case .hdrPassthrough:
            lastHDRDowngradeHintReason = nil
            session?.lastHDRDowngradeHintReason = nil
        case let .sdrRendered(_, reason):
            if (destination == .pin) != (reason == .pinCanonicalSDR) { return }
            if reason == .formatDoesNotSupportHDR, !snapshot.preferHDRHEIC { return }
            guard lastHDRDowngradeHintReason != reason else { return }
            lastHDRDowngradeHintReason = reason
            session?.lastHDRDowngradeHintReason = reason
            onStatusMessage?(Self.hdrDowngradeHintMessage(for: reason))
        }
    }

    static func hdrDowngradeHintMessage(for reason: DowngradeReason) -> String {
        switch reason {
        case .hdrDisabledOrUnavailable: L10n.tr("capture.hdr.downgrade.unavailable")
        case .annotationsPresent: L10n.tr("capture.hdr.downgrade.annotations")
        case .nonDefaultExportStyle: L10n.tr("capture.hdr.downgrade.exportStyle")
        case .contentZoomed: L10n.tr("capture.hdr.downgrade.contentZoom")
        case .replayBakedBase: L10n.tr("capture.hdr.downgrade.replay")
        case .crossTileSelection: L10n.tr("capture.hdr.downgrade.crossTile")
        case .formatDoesNotSupportHDR: L10n.tr("capture.hdr.downgrade.format")
        case .pinCanonicalSDR: L10n.tr("capture.hdr.downgrade.pin")
        case .sdrOnlyDestination: L10n.tr("capture.hdr.downgrade.destination")
        }
    }
}
