import AppKit

@MainActor
enum HUDCardStyle {
    static func apply(
        to view: NSVisualEffectView,
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .withinWindow,
        cornerRadius: CGFloat = 12,
        borderColor: NSColor = NSColor.labelColor.withAlphaComponent(0.14)
    ) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = false
        view.layer?.borderWidth = 1
        view.layer?.borderColor = borderColor.cgColor
    }
}
