import AppKit

/// Injectable activation policy controller for verifying modal panel policy order without changing Dock behavior.
@MainActor
protocol SavePanelActivationControlling: AnyObject {
    func activateForSavePanel() -> NSApplication.ActivationPolicy?
    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?)
}

@MainActor
final class NSAppActivationPolicyController: SavePanelActivationControlling {
    func activateForSavePanel() -> NSApplication.ActivationPolicy? {
        let current = NSApp.activationPolicy()
        let previousPolicy = current == .regular ? nil : current
        if previousPolicy != nil {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
        return previousPolicy
    }

    func restoreAfterSavePanel(previousPolicy: NSApplication.ActivationPolicy?) {
        guard let previousPolicy else { return }
        NSApp.setActivationPolicy(previousPolicy)
    }
}

/// Shared cancellable async presentation session for `NSSavePanel` and `NSOpenPanel`.
@MainActor
final class AsyncModalPanelSession<Panel: NSSavePanel> {
    let panel: Panel
    private let onComplete: (() -> Void)?
    private var onFinish: (@MainActor () -> Void)?
    private var continuation: CheckedContinuation<URL?, Never>?
    private(set) var isCompleted = false

    init(panel: Panel, onComplete: (() -> Void)? = nil) {
        self.panel = panel
        self.onComplete = onComplete
    }

    func run(
        panelRunner: (@MainActor (Panel, @escaping (URL?) -> Void) -> Void)?,
        onFinish: @escaping @MainActor () -> Void
    ) async -> URL? {
        guard !isCompleted, continuation == nil else { return nil }
        self.onFinish = onFinish
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                if Task.isCancelled {
                    complete(nil, closePanel: true)
                    return
                }
                let deliver: @MainActor (URL?) -> Void = { [weak self] url in
                    self?.complete(url, closePanel: false)
                }
                if let panelRunner {
                    panelRunner(panel) { url in
                        if Thread.isMainThread {
                            MainActor.assumeIsolated { deliver(url) }
                        } else {
                            Task { @MainActor in deliver(url) }
                        }
                    }
                } else {
                    panel.begin { [weak panel] response in
                        Task { @MainActor in
                            deliver(response == .OK ? panel?.url : nil)
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.complete(nil, closePanel: true)
            }
        }
    }

    func complete(_ url: URL?, closePanel: Bool = false) {
        guard !isCompleted, let continuation else { return }
        isCompleted = true
        self.continuation = nil
        let finish = onFinish
        onFinish = nil
        finish?()
        if closePanel { panel.close() }
        onComplete?()
        continuation.resume(returning: url)
    }
}
