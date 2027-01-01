import AppKit
import QuartzCore

/// Shared AppKit layer animation helpers (AppKit `layer.anchorPoint` defaults to `(0, 0)`).
@MainActor
enum SettingsAnimation {
    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func withoutImplicitActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    static func layerPosition(for frame: CGRect, anchorPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: frame.minX + frame.width * anchorPoint.x,
            y: frame.minY + frame.height * anchorPoint.y
        )
    }

    static func centeredTransform(scaleX: CGFloat, scaleY: CGFloat, in bounds: CGRect) -> CATransform3D {
        let centerX = bounds.midX
        let centerY = bounds.midY
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, centerX, centerY, 0)
        transform = CATransform3DScale(transform, scaleX, scaleY, 1)
        transform = CATransform3DTranslate(transform, -centerX, -centerY, 0)
        return transform
    }
}

/// Liquid Glass pill that glides behind the selected sidebar row.
/// Uses native `NSGlassEffectView` on macOS 26+ and a translucent fallback pill on macOS 14–15.
@MainActor
final class SettingsSidebarSelectionView: NSView {
    var isWindowActive = true {
        didSet {
            guard oldValue != isWindowActive else { return }
            applyAppearance()
        }
    }

    /// Separate inner container so centered travel/press transforms never conflict with AppKit `frame`.
    private let morphContainer = NSView()
    private var nativeGlassView: NSView?
    private var fallbackView: SettingsFallbackSelectionView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        wantsLayer = true
        layer?.masksToBounds = false

        morphContainer.wantsLayer = true
        morphContainer.layer?.masksToBounds = false
        morphContainer.frame = bounds
        morphContainer.autoresizingMask = [.width, .height]
        addSubview(morphContainer)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: morphContainer.bounds)
            glass.autoresizingMask = [.width, .height]
            glass.contentView = NSView(frame: glass.bounds)
            morphContainer.addSubview(glass)
            nativeGlassView = glass
        } else {
            let fallback = SettingsFallbackSelectionView(frame: morphContainer.bounds)
            fallback.autoresizingMask = [.width, .height]
            morphContainer.addSubview(fallback)
            fallbackView = fallback
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var isOpaque: Bool { false }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        morphContainer.frame = bounds
        if #available(macOS 26.0, *), let glass = nativeGlassView as? NSGlassEffectView {
            glass.cornerRadius = bounds.height / 2
        } else {
            fallbackView?.needsDisplay = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func animateLiquidTravel(verticalDistance: CGFloat) {
        guard verticalDistance > 4 else { return }
        let rows = min(verticalDistance / max(morphContainer.bounds.height, 1), 4)
        let stretchY = 1 + min(0.14, 0.035 * rows)
        let squeezeX = 1 - min(0.028, 0.008 * rows)
        addMorphAnimation(
            scales: [(1, 1), (squeezeX, stretchY), (1.01, 0.985), (1, 1)],
            keyTimes: [0, 0.28, 0.68, 1],
            timings: [
                CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1),
                CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.2, 1),
                CAMediaTimingFunction(name: .easeOut)
            ],
            duration: 0.34,
            key: "liquidTravelMorph"
        )
    }

    func animatePressPulse() {
        addMorphAnimation(
            scales: [(1, 1), (0.975, 0.955), (1, 1)],
            keyTimes: [0, 0.35, 1],
            timings: [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            ],
            duration: 0.24,
            key: "liquidPressPulse"
        )
    }

    private func addMorphAnimation(
        scales: [(CGFloat, CGFloat)],
        keyTimes: [NSNumber],
        timings: [CAMediaTimingFunction],
        duration: CFTimeInterval,
        key: String
    ) {
        guard !SettingsAnimation.reduceMotion,
              let morphLayer = morphContainer.layer,
              morphContainer.bounds.width > 1,
              morphContainer.bounds.height > 1 else { return }
        let bounds = morphContainer.bounds
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = scales.map { scaleX, scaleY in
            NSValue(caTransform3D: SettingsAnimation.centeredTransform(scaleX: scaleX, scaleY: scaleY, in: bounds))
        }
        animation.keyTimes = keyTimes
        animation.timingFunctions = timings
        animation.duration = duration
        morphLayer.add(animation, forKey: key)
    }

    private func applyAppearance() {
        if #available(macOS 26.0, *), let glass = nativeGlassView as? NSGlassEffectView {
            let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let accent = SettingsPalette.resolved(SettingsPalette.accent, appearance: effectiveAppearance)
            glass.style = .regular
            glass.cornerRadius = bounds.height / 2
            glass.tintColor = isWindowActive ? accent.withAlphaComponent(isDark ? 0.16 : 0.10) : nil
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = true
            }
            layer?.shadowOpacity = 0
            return
        }
        fallbackView?.isWindowActive = isWindowActive
        fallbackView?.needsDisplay = true
    }
}

@MainActor
private final class SettingsFallbackSelectionView: NSView {
    var isWindowActive = true

    override var isOpaque: Bool { false }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_: NSRect) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let radius: CGFloat = 8
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let base = SettingsPalette.resolved(SettingsPalette.selected, appearance: effectiveAppearance)
            let fill = isWindowActive ? base : base.withAlphaComponent(base.alphaComponent * 0.65)
            fill.setFill()
            path.fill()

            let hairline = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(isDark ? 0.12 : 0.06)
            hairline.setStroke()
            let insetPath = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                xRadius: radius - 0.5,
                yRadius: radius - 0.5
            )
            insetPath.lineWidth = 0.5
            insetPath.stroke()
        }
    }
}
