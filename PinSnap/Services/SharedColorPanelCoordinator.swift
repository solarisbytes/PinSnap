import AppKit

/// Owns the shared NSColorPanel session for floating toolbars so unrelated views do not close or retarget it
/// accidentally.
@MainActor
final class SharedColorPanelCoordinator {
    static let shared = SharedColorPanelCoordinator()

    private(set) weak var owner: AnyObject?
    private var savedLevel: NSWindow.Level?
    private var savedCollectionBehavior: NSWindow.CollectionBehavior?

    private init() {}

    func present(owner: AnyObject, target: AnyObject, action: Selector, color: NSColor) {
        let panel = NSColorPanel.shared
        if savedLevel == nil {
            savedLevel = panel.level
            savedCollectionBehavior = panel.collectionBehavior
        }
        self.owner = owner
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        panel.showsAlpha = false
        panel.setTarget(target)
        panel.setAction(action)
        panel.color = color
        panel.orderFront(nil)
    }

    func dismissIfOwned(by owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        let levelToRestore = savedLevel
        let behaviorToRestore = savedCollectionBehavior
        savedLevel = nil
        savedCollectionBehavior = nil
        guard NSColorPanel.sharedColorPanelExists else { return }
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        if let levelToRestore {
            panel.level = levelToRestore
        }
        if let behaviorToRestore {
            panel.collectionBehavior = behaviorToRestore
        }
        panel.orderOut(nil)
    }

    /// Closes the color panel only when no floating toolbar session currently claims it.
    func closeUnownedPanel() {
        guard owner == nil, NSColorPanel.sharedColorPanelExists else { return }
        NSColorPanel.shared.orderOut(nil)
    }
}
