import AppKit
import Carbon.HIToolbox

@MainActor
final class RecordingRegionSelectionController {
    var onSelection: (@MainActor (RecordScreenRequest) -> Void)?
    var windowSnappingEnabledProvider: (@MainActor () -> Bool)?
    var screenDescriptorsProvider: (@MainActor () -> [RecordingSelectionScreen])?
    var ordersWindowsFront = true

    private(set) var overlayWindows: [OverlayWindow] = []
    private(set) var isSelecting = false
    private var previousFrontmostApp: NSRunningApplication?
    private var keyMonitor: Any?

    @discardableResult
    func beginSelection() -> Bool {
        guard !isSelecting else {
            surface()
            return true
        }
        let descriptors = screenDescriptorsProvider?() ?? Self.currentScreenDescriptors(
            windowSnappingEnabled: windowSnappingEnabledProvider?() ?? false
        )
        let usableScreens = descriptors.filter { $0.frame.width > 0 && $0.frame.height > 0 }
        guard !usableScreens.isEmpty else { return false }
        if ordersWindowsFront {
            previousFrontmostApp = NSWorkspace.shared.frontmostApplication
        }
        isSelecting = true
        var windows: [OverlayWindow] = []
        for screen in usableScreens {
            let hint = screen.snapCandidates.isEmpty
                ? L10n.tr("record.selection.hint")
                : L10n.tr("record.selection.hintWithSnap")
            let view = RecordingRegionOverlayView(screen: screen, hintText: hint)
            view.onConfirm = { [weak self, weak view] rect in
                guard let self, let view else { return }
                completeSelection(from: view, localRect: rect)
            }
            view.onCancel = { [weak self] in
                self?.cancelSelection()
            }
            let window = OverlayWindow(screenFrame: screen.frame, contentView: view)
            window.sharingType = .none
            windows.append(window)
        }
        overlayWindows = windows
        if ordersWindowsFront {
            installKeyMonitor()
            NSApp.activate(ignoringOtherApps: true)
            for window in overlayWindows {
                window.orderFront(nil)
            }
            focusKeyOverlayWindow()
        }
        return true
    }

    func cancelSelection(restoreFocus: Bool = true) {
        guard isSelecting else { return }
        dismissSelection(restoreFocus: restoreFocus)
    }

    func surface() {
        guard isSelecting, ordersWindowsFront else { return }
        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
        for window in overlayWindows {
            window.orderFrontRegardless()
        }
        focusKeyOverlayWindow()
    }

    private func focusKeyOverlayWindow() {
        let mouseLocation = NSEvent.mouseLocation
        let keyWindow = overlayWindows.first { $0.frame.contains(mouseLocation) } ?? overlayWindows.first
        keyWindow?.makeKeyAndOrderFront(nil)
        keyWindow?.makeFirstResponder(keyWindow?.contentView)
    }

    private func completeSelection(from view: RecordingRegionOverlayView, localRect: CGRect) {
        guard isSelecting, let request = RecordingSelectionRequestBuilder.makeRequest(
            screen: view.screen,
            localSelectionRect: localRect,
            overlayWindowNumbers: overlayWindows.map(\.windowNumber).filter { $0 > 0 }
        ) else { return }
        dismissSelection(restoreFocus: true)
        onSelection?(request)
    }

    private func dismissSelection(restoreFocus: Bool) {
        isSelecting = false
        removeKeyMonitor()
        let windows = overlayWindows
        overlayWindows = []
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        if restoreFocus, ordersWindowsFront {
            restorePreviousAppFocus()
        } else {
            previousFrontmostApp = nil
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, isSelecting else { return event }
            if Int(event.keyCode) == kVK_Escape {
                cancelSelection()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func restorePreviousAppFocus() {
        let app = previousFrontmostApp
        previousFrontmostApp = nil
        if let app, !app.isTerminated, app.bundleIdentifier != Bundle.main.bundleIdentifier {
            app.activate()
        } else if NSApp.isActive {
            NSApp.deactivate()
        }
    }

    private static func currentScreenDescriptors(
        windowSnappingEnabled: Bool
    ) -> [RecordingSelectionScreen] {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return [] }
        let primaryMaxY = screens.first?.frame.maxY ?? screens[0].frame.maxY
        return screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            let candidates = windowSnappingEnabled
                ? WindowSnappingService.currentScreenCandidates(
                    screenFrame: screen.frame,
                    primaryMaxY: primaryMaxY
                )
                : []
            return RecordingSelectionScreen(
                displayID: number.uint32Value,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                scale: screen.backingScaleFactor,
                snapCandidates: candidates
            )
        }
    }
}
