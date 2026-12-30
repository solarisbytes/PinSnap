import AppKit

@MainActor
enum HUDCardStyle {
    static func apply(
        to view: NSVisualEffectView,
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .withinWindow,
        cornerRadius: CGFloat = 12,
        borderColor: NSColor = HUDStyle.border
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

    static func applyCapsuleSurface(
        to container: NSView,
        cornerRadius: CGFloat,
        tint: NSColor = HUDStyle.surfaceStrong.withAlphaComponent(0.72),
        borderColor: NSColor = HUDStyle.border,
        shadowOpacity: Float,
        shadowRadius: CGFloat,
        shadowOffsetY: CGFloat
    ) {
        container.wantsLayer = true
        container.layer?.cornerRadius = cornerRadius
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = borderColor.cgColor
        HUDStyle.applyShadow(
            to: container.layer,
            opacity: shadowOpacity,
            radius: shadowRadius,
            offsetY: shadowOffsetY
        )
        container.layer?.masksToBounds = false

        let blurView = NSVisualEffectView()
        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.wantsLayer = true
        blurView.layer?.cornerRadius = cornerRadius
        blurView.layer?.masksToBounds = true

        let tintView = NSView()
        tintView.wantsLayer = true
        tintView.layer?.backgroundColor = tint.cgColor
        tintView.layer?.cornerRadius = cornerRadius

        for subview in [blurView, tintView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                subview.topAnchor.constraint(equalTo: container.topAnchor),
                subview.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
    }
}
