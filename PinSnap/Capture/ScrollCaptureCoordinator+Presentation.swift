import AppKit

extension ScrollCaptureCoordinator {
    struct SnapshotPresentation {
        let statusText: String
        let isWarning: Bool
        let borderColor: NSColor
        let thumbnail: CGImage?
    }

    func presentation(for snapshot: ScrollStitchingWorker.Snapshot) -> SnapshotPresentation? {
        switch snapshot.status {
        case .initialized:
            makePresentation(L10n.tr("scroll.status.scrollDown"), thumbnail: snapshot.thumbnail)
        case .appended:
            makePresentation(
                L10n.format("scroll.status.stitchedFrames", snapshot.frameCount),
                thumbnail: snapshot.thumbnail
            )
        case .unchanged:
            nil
        case .scrolledUp:
            makePresentation(L10n.tr("scroll.status.scrolledUp"), thumbnail: nil)
        case .noOverlap:
            makePresentation(L10n.tr("scroll.status.noOverlap"), warning: true, thumbnail: nil)
        case .widthMismatch:
            makePresentation(L10n.tr("scroll.status.widthMismatch"), warning: true, thumbnail: nil)
        case .invalidFrame:
            makePresentation(L10n.tr("scroll.status.invalidFrame"), warning: true, thumbnail: nil)
        case .limitReached:
            makePresentation(L10n.tr("scroll.status.limitReached"), warning: true, thumbnail: snapshot.thumbnail)
        }
    }

    private func makePresentation(
        _ text: String,
        warning: Bool = false,
        thumbnail: CGImage?
    ) -> SnapshotPresentation {
        SnapshotPresentation(
            statusText: text,
            isWarning: warning,
            borderColor: warning ? .systemOrange : .controlAccentColor,
            thumbnail: thumbnail
        )
    }
}
